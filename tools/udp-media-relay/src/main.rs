use anyhow::{anyhow, bail, Context, Result};
use quinn::{Connection, Endpoint, ServerConfig};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use std::{collections::HashMap, net::SocketAddr, path::PathBuf, sync::Arc, time::Duration};
use tokio::{
    sync::{oneshot, Mutex, Semaphore},
    time::timeout,
};

const ALPN: &[u8] = b"deskbridge-media/1";
const CONTROL_LEN: usize = 69;
const DATAGRAM_LIMIT: usize = 1200;

#[derive(Debug)]
struct Args {
    bind: SocketAddr,
    cert_der: PathBuf,
    key_pkcs8_der: PathBuf,
    max_connections: usize,
    pair_timeout_secs: u64,
}

impl Args {
    fn parse() -> Result<Self> {
        let mut bind: SocketAddr = "127.0.0.1:4433".parse()?;
        let mut cert_der = None;
        let mut key_pkcs8_der = None;
        let mut max_connections = 256;
        let mut pair_timeout_secs = 15;
        let mut arguments = std::env::args().skip(1);
        while let Some(argument) = arguments.next() {
            let value = |arguments: &mut std::iter::Skip<std::env::Args>, option: &str| {
                arguments
                    .next()
                    .ok_or_else(|| anyhow!("{option} requires a value"))
            };
            match argument.as_str() {
                "--bind" => bind = value(&mut arguments, "--bind")?.parse()?,
                "--cert-der" => {
                    cert_der = Some(PathBuf::from(value(&mut arguments, "--cert-der")?))
                }
                "--key-pkcs8-der" => {
                    key_pkcs8_der = Some(PathBuf::from(value(&mut arguments, "--key-pkcs8-der")?))
                }
                "--max-connections" => {
                    max_connections = value(&mut arguments, "--max-connections")?.parse()?
                }
                "--pair-timeout-secs" => {
                    pair_timeout_secs = value(&mut arguments, "--pair-timeout-secs")?.parse()?
                }
                "--help" | "-h" => {
                    println!("Usage: udp-media-relay --cert-der PATH --key-pkcs8-der PATH [--bind IP:PORT] [--max-connections N] [--pair-timeout-secs N]");
                    std::process::exit(0);
                }
                other => bail!("unknown option: {other}"),
            }
        }
        Ok(Self {
            bind,
            cert_der: cert_der.ok_or_else(|| anyhow!("--cert-der is required"))?,
            key_pkcs8_der: key_pkcs8_der.ok_or_else(|| anyhow!("--key-pkcs8-der is required"))?,
            max_connections,
            pair_timeout_secs,
        })
    }
}

#[derive(Clone, Copy, Hash, PartialEq, Eq)]
struct Token([u8; 32]);

#[derive(Clone, Copy, PartialEq, Eq)]
enum Role {
    Host,
    Viewer,
}

struct PairState {
    paired: bool,
    host: Option<Connection>,
    viewer: Option<Connection>,
    waiting_host: Option<oneshot::Sender<Connection>>,
    waiting_viewer: Option<oneshot::Sender<Connection>>,
}

type Pairs = Arc<Mutex<HashMap<Token, PairState>>>;

#[tokio::main]
async fn main() -> Result<()> {
    let args = Args::parse()?;
    if args.max_connections == 0
        || args.max_connections > Semaphore::MAX_PERMITS
        || args.pair_timeout_secs == 0
    {
        bail!("connection limit and pairing timeout must be positive and within supported bounds");
    }
    let key = std::env::var("DESKBRIDGE_UDP_ACCESS_KEY")
        .context("DESKBRIDGE_UDP_ACCESS_KEY must contain the shared secret as hex")?;
    let access_key = hex::decode(key).context("access key is not valid hex")?;
    if access_key.len() != 32 {
        bail!("access key must be exactly 32 bytes (64 hex characters)");
    }

    let cert = std::fs::read(&args.cert_der).context("read certificate DER")?;
    let key = std::fs::read(&args.key_pkcs8_der).context("read PKCS#8 private key DER")?;
    let mut tls = rustls::ServerConfig::builder()
        .with_no_client_auth()
        .with_single_cert(
            vec![CertificateDer::from(cert)],
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key)),
        )
        .context("configure TLS certificate and private key")?;
    tls.alpn_protocols = vec![ALPN.to_vec()];

    let mut server = ServerConfig::with_crypto(Arc::new(
        quinn::crypto::rustls::QuicServerConfig::try_from(tls).context("configure QUIC TLS")?,
    ));
    let transport = Arc::get_mut(&mut server.transport).context("shared transport config")?;
    transport.max_concurrent_bidi_streams(1_u8.into());
    transport.max_concurrent_uni_streams(0_u8.into());
    transport.max_idle_timeout(Some(Duration::from_secs(30).try_into()?));
    transport.datagram_receive_buffer_size(Some(1024 * 1024));
    transport.datagram_send_buffer_size(1024 * 1024);

    let endpoint = Endpoint::server(server, args.bind).context("bind QUIC endpoint")?;
    eprintln!("UDP media relay listening on {}", endpoint.local_addr()?);
    let pairs: Pairs = Arc::new(Mutex::new(HashMap::new()));
    let permits = Arc::new(Semaphore::new(args.max_connections));
    let secret = Arc::new(access_key);
    loop {
        let Some(incoming) = endpoint.accept().await else {
            break;
        };
        let Ok(permit) = permits.clone().try_acquire_owned() else {
            incoming.refuse();
            continue;
        };
        let pairs = pairs.clone();
        let secret = secret.clone();
        let pair_timeout = Duration::from_secs(args.pair_timeout_secs);
        tokio::spawn(async move {
            let _permit = permit;
            let Ok(connection) = incoming.await else {
                return;
            };
            if let Err(error) =
                serve_connection(connection.clone(), pairs.clone(), secret, pair_timeout).await
            {
                // Never include handshake payloads, tokens, addresses, or secrets in logs.
                eprintln!("relay connection closed: {error:#}");
            }
            connection.close(0_u32.into(), b"session ended");
        });
    }
    Ok(())
}

async fn serve_connection(
    connection: Connection,
    pairs: Pairs,
    access_key: Arc<Vec<u8>>,
    pair_timeout: Duration,
) -> Result<()> {
    let (mut response, role, token) = timeout(pair_timeout, read_control(&connection, &access_key))
        .await
        .context("control handshake timed out")??;
    let peer = match register(&pairs, token, role, connection.clone()).await? {
        Registration::Matched(peer) => peer,
        Registration::Waiting(receiver) => {
            tokio::select! {
                result = timeout(pair_timeout, receiver) => match result {
                    Ok(Ok(peer)) => peer,
                    Ok(Err(_)) => {
                        expire_pair(&pairs, token).await;
                        bail!("pair closed while waiting");
                    }
                    Err(_) => {
                        expire_pair(&pairs, token).await;
                        bail!("pairing timed out");
                    }
                },
                _ = connection.closed() => {
                    expire_pair(&pairs, token).await;
                    bail!("connection closed while waiting for pair");
                }
            }
        }
    };

    let relay_result = async {
        // Reply on the first bidirectional control stream after both roles are paired.
        response
            .write_all(&[1])
            .await
            .context("write pairing response")?;
        response.finish().context("finish pairing response")?;
        relay_host_datagrams(connection.clone(), peer.clone(), role).await
    }
    .await;
    connection.close(0_u32.into(), b"peer disconnected");
    peer.close(0_u32.into(), b"peer disconnected");
    pairs.lock().await.remove(&token);
    relay_result
}

enum Registration {
    Matched(Connection),
    Waiting(oneshot::Receiver<Connection>),
}

async fn expire_pair(pairs: &Pairs, token: Token) {
    if let Some(state) = pairs.lock().await.remove(&token) {
        if let Some(host) = state.host {
            host.close(0_u32.into(), b"pairing expired");
        }
        if let Some(viewer) = state.viewer {
            viewer.close(0_u32.into(), b"pairing expired");
        }
    }
}

async fn register(
    pairs: &Pairs,
    token: Token,
    role: Role,
    connection: Connection,
) -> Result<Registration> {
    let (tx, rx) = oneshot::channel();
    let mut map = pairs.lock().await;
    let state = map.entry(token).or_insert_with(|| PairState {
        paired: false,
        host: None,
        viewer: None,
        waiting_host: None,
        waiting_viewer: None,
    });
    if state.paired {
        bail!("pairing token is already in use");
    }
    match role {
        Role::Host => {
            if state.host.is_some() {
                bail!("duplicate host role for pairing token");
            }
            state.host = Some(connection.clone());
            if let Some(peer) = state.viewer.take() {
                state.paired = true;
                if let Some(waiter) = state.waiting_viewer.take() {
                    let _ = waiter.send(connection);
                }
                Ok(Registration::Matched(peer))
            } else {
                state.waiting_host = Some(tx);
                Ok(Registration::Waiting(rx))
            }
        }
        Role::Viewer => {
            if state.viewer.is_some() {
                bail!("duplicate viewer role for pairing token");
            }
            state.viewer = Some(connection.clone());
            if let Some(peer) = state.host.take() {
                state.paired = true;
                if let Some(waiter) = state.waiting_host.take() {
                    let _ = waiter.send(connection);
                }
                Ok(Registration::Matched(peer))
            } else {
                state.waiting_viewer = Some(tx);
                Ok(Registration::Waiting(rx))
            }
        }
    }
}

async fn read_control(
    connection: &Connection,
    access_key: &[u8],
) -> Result<(quinn::SendStream, Role, Token)> {
    let (send, mut recv) = connection
        .accept_bi()
        .await
        .context("await control stream")?;
    let mut control = [0_u8; CONTROL_LEN];
    recv.read_exact(&mut control)
        .await
        .context("read control record")?;
    let mut extra = [0_u8; 1];
    let eof = recv
        .read(&mut extra)
        .await
        .context("read control FIN")?
        .is_none();
    if !eof {
        bail!("control record must be exactly 69 bytes followed by FIN");
    }
    if &control[..4] != b"DBM1" {
        bail!("invalid control magic");
    }
    if !constant_time_equal(&control[5..37], access_key) {
        bail!("access denied");
    }
    let role = match control[4] {
        1 => Role::Host,
        2 => Role::Viewer,
        _ => bail!("invalid role"),
    };
    let mut token = [0; 32];
    token.copy_from_slice(&control[37..69]);
    Ok((send, role, Token(token)))
}

fn constant_time_equal(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter()
        .zip(b)
        .fold(0_u8, |diff, (left, right)| diff | (left ^ right))
        == 0
}

async fn relay_host_datagrams(connection: Connection, peer: Connection, role: Role) -> Result<()> {
    if role == Role::Viewer {
        tokio::select! {
            _ = connection.closed() => bail!("local peer disconnected"),
            _ = peer.closed() => bail!("paired peer disconnected"),
        }
    }
    let mut received = 0_u64;
    let mut forwarded = 0_u64;
    let mut dropped = 0_u64;
    let mut bytes = 0_u64;
    let mut last_received = 0_u64;
    let mut tick = tokio::time::interval(Duration::from_secs(1));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    loop {
        tokio::select! {
            _ = connection.closed() => bail!("local peer disconnected"),
            _ = peer.closed() => bail!("paired peer disconnected"),
            _ = tick.tick() => {
                if received > last_received {
                    let role = if role == Role::Host { "host" } else { "viewer" };
                    eprintln!(
                        "UDP media relay stats role={role} received={received} forwarded={forwarded} dropped={dropped} bytes={bytes}"
                    );
                    last_received = received;
                }
            }
            datagram = connection.read_datagram() => {
                let datagram = datagram.context("read media datagram")?;
                received = received.saturating_add(1);
                bytes = bytes.saturating_add(datagram.len() as u64);
                if datagram.len() <= DATAGRAM_LIMIT {
                    if let Err(err) = peer.send_datagram(datagram) {
                        dropped = dropped.saturating_add(1);
                        return Err(anyhow::Error::new(err)).context("forward media datagram");
                    }
                    forwarded = forwarded.saturating_add(1);
                } else {
                    dropped = dropped.saturating_add(1);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    #[test]
    fn access_key_comparison_requires_equal_length_and_equal_bytes() {
        assert!(constant_time_equal(b"secret", b"secret"));
        assert!(!constant_time_equal(b"secret", b"secreT"));
        assert!(!constant_time_equal(b"secret", b"secret!"));
    }

    #[tokio::test]
    async fn loopback_quic_pairs_and_forwards_only_host_datagrams() -> Result<()> {
        let generated = rcgen::generate_simple_self_signed(vec!["localhost".into()])?;
        let cert = CertificateDer::from(generated.cert.der().to_vec());
        let mut roots = rustls::RootCertStore::empty();
        roots.add(cert.clone())?;
        let mut client_tls = rustls::ClientConfig::builder()
            .with_root_certificates(roots)
            .with_no_client_auth();
        client_tls.alpn_protocols = vec![ALPN.to_vec()];
        let client_crypto = quinn::crypto::rustls::QuicClientConfig::try_from(client_tls)?;
        let client_config = quinn::ClientConfig::new(Arc::new(client_crypto));

        let mut server_tls = rustls::ServerConfig::builder()
            .with_no_client_auth()
            .with_single_cert(
                vec![cert],
                PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(generated.key_pair.serialize_der())),
            )?;
        server_tls.alpn_protocols = vec![ALPN.to_vec()];
        let mut server_config = ServerConfig::with_crypto(Arc::new(
            quinn::crypto::rustls::QuicServerConfig::try_from(server_tls)?,
        ));
        let transport = Arc::get_mut(&mut server_config.transport).context("transport config")?;
        transport.max_concurrent_bidi_streams(1_u8.into());
        transport.max_concurrent_uni_streams(0_u8.into());
        transport.max_idle_timeout(Some(Duration::from_secs(30).try_into()?));
        transport.datagram_receive_buffer_size(Some(1024 * 1024));
        transport.datagram_send_buffer_size(1024 * 1024);
        let server = Endpoint::server(server_config, "127.0.0.1:0".parse()?)?;
        let server_addr = server.local_addr()?;
        let pairs: Pairs = Arc::new(Mutex::new(HashMap::new()));
        let secret = Arc::new(vec![0x4a; 32]);
        let relay_pairs = pairs.clone();
        let relay_secret = secret.clone();
        let server_task = tokio::spawn(async move {
            for _ in 0..2 {
                if let Some(incoming) = server.accept().await {
                    let pairs = relay_pairs.clone();
                    let secret = relay_secret.clone();
                    tokio::spawn(async move {
                        if let Ok(connection) = incoming.await {
                            let _ =
                                serve_connection(connection, pairs, secret, Duration::from_secs(2))
                                    .await;
                        }
                    });
                }
            }
        });

        let mut client_endpoint = Endpoint::client("127.0.0.1:0".parse()?)?;
        client_endpoint.set_default_client_config(client_config);
        let host = client_endpoint.connect(server_addr, "localhost")?.await?;
        let viewer = client_endpoint.connect(server_addr, "localhost")?.await?;
        let token = [0x71; 32];
        let host_stream = open_control(&host, 1, &secret, &token).await?;
        let viewer_stream = open_control(&viewer, 2, &secret, &token).await?;
        let (_host_send, mut host_recv) = host_stream;
        let (_viewer_send, mut viewer_recv) = viewer_stream;
        let mut host_ack = [0; 1];
        let mut viewer_ack = [0; 1];
        timeout(Duration::from_secs(2), host_recv.read_exact(&mut host_ack)).await??;
        timeout(
            Duration::from_secs(2),
            viewer_recv.read_exact(&mut viewer_ack),
        )
        .await??;
        assert_eq!(host_ack, [1]);
        assert_eq!(viewer_ack, [1]);
        assert_eq!(host_recv.read(&mut [0; 1]).await?, None);
        assert_eq!(viewer_recv.read(&mut [0; 1]).await?, None);

        host.send_datagram(b"media-frame".to_vec().into())?;
        let datagram = timeout(Duration::from_secs(2), viewer.read_datagram()).await??;
        assert_eq!(datagram.as_ref(), b"media-frame");
        assert!(timeout(Duration::from_millis(150), host.read_datagram())
            .await
            .is_err());
        viewer.send_datagram(b"viewer-input".to_vec().into())?;
        assert!(timeout(Duration::from_millis(150), host.read_datagram())
            .await
            .is_err());

        host.close(0_u32.into(), b"test complete");
        viewer.close(0_u32.into(), b"test complete");
        client_endpoint.close(0_u32.into(), b"test complete");
        server_task.abort();
        Ok(())
    }

    async fn open_control(
        connection: &Connection,
        role: u8,
        secret: &[u8],
        token: &[u8; 32],
    ) -> Result<(quinn::SendStream, quinn::RecvStream)> {
        let (mut send, recv) = connection.open_bi().await?;
        let mut record = [0; CONTROL_LEN];
        record[..4].copy_from_slice(b"DBM1");
        record[4] = role;
        record[5..37].copy_from_slice(secret);
        record[37..].copy_from_slice(token);
        send.write_all(&record).await?;
        send.finish()?;
        Ok((send, recv))
    }
}
