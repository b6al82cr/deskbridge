use base::message_proto::{message, misc, video_frame, Message, Misc};
use hbb_common::{
    anyhow::{bail, Context},
    bytes::{BufMut, Bytes, BytesMut},
    log,
    protobuf::Message as _,
    sodiumoxide::{crypto::secretbox, randombytes::randombytes_into},
    tokio::{self, time::Instant},
    ResultType,
};
use quinn::{crypto::rustls::QuicClientConfig, Connection, Endpoint, TransportConfig};
use rustls::{pki_types::CertificateDer, RootCertStore};
use std::{collections::BTreeMap, env, fs, net::SocketAddr, sync::Arc, time::Duration};

const ALPN: &[u8] = b"deskbridge-media/1";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const GAP_TIMEOUT: Duration = Duration::from_millis(85);
const REORDER_GRACE: Duration = Duration::from_millis(6);
const MAX_REPAIR_CHUNKS: usize = 32;
const MAX_OUTSTANDING_REPAIRS: usize = 4;
const FRAME_MAX: usize = 768 * 1024;
const BUFFER: usize = 1024 * 1024;
const CHUNK: usize = 1080;
const HEADER: usize = 16;
const OVERHEAD: usize = HEADER + secretbox::MACBYTES;
const WINDOW: u64 = 8;
const RECOVERY_GUARD_MAX_CHUNKS: usize = 16;

pub(crate) struct Config {
    address: SocketAddr,
    name: String,
    trust: CertificateDer<'static>,
    access: [u8; 32],
}

impl Config {
    pub(crate) fn load() -> Option<Self> {
        Self::load_inner().ok()
    }

    fn load_inner() -> ResultType<Self> {
        if env::var("DESKBRIDGE_UDP_MEDIA").as_deref() != Ok("1") {
            bail!("UDP media is off");
        }
        let address = env::var("DESKBRIDGE_UDP_RELAY_ADDR")?.parse::<SocketAddr>()?;
        let name = env::var("DESKBRIDGE_UDP_RELAY_NAME")?;
        let path =
            env::var_os("DESKBRIDGE_UDP_RELAY_CERT_DER").context("missing relay certificate")?;
        if fs::metadata(&path)?.len() > 32 * 1024 {
            bail!("relay certificate is too large");
        }
        let trust = CertificateDer::from(fs::read(path)?);
        let mut access = [0; 32];
        hex::decode_to_slice(env::var("DESKBRIDGE_UDP_ACCESS_KEY")?, &mut access)?;
        Ok(Self {
            address,
            name,
            trust,
            access,
        })
    }

    pub(crate) async fn open(&self, offer: &Offer, role: Role) -> ResultType<Link> {
        tokio::time::timeout(CONNECT_TIMEOUT, self.open_inner(offer, role))
            .await
            .context("UDP media pairing timed out")?
    }

    async fn open_inner(&self, offer: &Offer, role: Role) -> ResultType<Link> {
        let mut roots = RootCertStore::empty();
        roots.add(self.trust.clone())?;
        let mut tls = rustls::ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::ring::default_provider(),
        ))
        .with_safe_default_protocol_versions()?
        .with_root_certificates(roots)
        .with_no_client_auth();
        tls.alpn_protocols = vec![ALPN.to_vec()];

        let mut transport = TransportConfig::default();
        transport.datagram_receive_buffer_size(Some(BUFFER));
        transport.datagram_send_buffer_size(BUFFER);
        transport.keep_alive_interval(Some(Duration::from_secs(3)));
        let mut config = quinn::ClientConfig::new(Arc::new(QuicClientConfig::try_from(tls)?));
        config.transport_config(Arc::new(transport));
        let bind = if self.address.is_ipv4() {
            "0.0.0.0:0"
        } else {
            "[::]:0"
        };
        let mut endpoint = Endpoint::client(bind.parse()?)?;
        endpoint.set_default_client_config(config);
        let conn = endpoint.connect(self.address, &self.name)?.await?;
        let (mut send, mut recv) = conn.open_bi().await?;
        let mut hello = [0; 69];
        hello[..4].copy_from_slice(b"DBM1");
        hello[4] = role as u8;
        hello[5..37].copy_from_slice(&self.access);
        hello[37..].copy_from_slice(&offer.token);
        send.write_all(&hello).await?;
        send.finish()?;
        if recv.read_to_end(1).await? != [1] {
            bail!("UDP media relay rejected pairing");
        }
        Ok(Link {
            endpoint,
            conn,
            key: offer.key.clone(),
            seq: 0,
            resync: offer.resync && resync_enabled(),
            assembler: Assembler::default(),
            sent: SentFrames::default(),
            recovery_guard: None,
            admission: Admission::default(),
            requested: std::collections::BTreeMap::new(),
            role,
            stats: Stats {
                started: Some(Instant::now()),
                ..Default::default()
            },
        })
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Role {
    Host = 1,
    Viewer = 2,
}

#[derive(Clone)]
pub(crate) struct Offer {
    token: [u8; 32],
    key: secretbox::Key,
    pub(crate) resync: bool,
}

pub(crate) fn resync_enabled() -> bool {
    env::var("DESKBRIDGE_UDP_RESYNC").as_deref() == Ok("1")
}

impl Offer {
    pub(crate) fn new() -> Option<Self> {
        hbb_common::sodiumoxide::init().ok()?;
        let mut token = [0; 32];
        randombytes_into(&mut token);
        Some(Self {
            token,
            key: secretbox::gen_key(),
            resync: false,
        })
    }
}

pub(crate) enum Control {
    Offer(Offer),
    Bootstrap(u64),
    BootstrapAt { epoch: u64, next: u64 },
    RequestKeyframe(u64),
    Decoded(u64),
    Commit(u64),
    CommitAck(u64),
    Sending(u64),
    IdleCapable(u64),
    IdleCommit(u64),
    Resend(u64),
    ResendChunks(u64, Vec<u16>),
    Stop,
}

// A new Offer tag keeps both old/new pairings on TCP. The QUIC relay still
// forwards the same opaque datagrams and needs no update.
const OFFER: u8 = 5;
const BOOTSTRAP: u8 = 6;
const DECODED: u8 = 7;
const COMMIT: u8 = 8;
const STOP: u8 = 9;
const COMMIT_ACK: u8 = 10;
const RESEND: u8 = 11;
const RESEND_CHUNKS: u8 = 12;
const OFFER_RESYNC: u8 = 13;
const BOOTSTRAP_AT: u8 = 14;
const REQUEST_KEYFRAME: u8 = 15;
const SENDING: u8 = 16;
const IDLE_CAPABLE: u8 = 17;
const IDLE_COMMIT: u8 = 18;

fn epoch_message(tag: u8, epoch: u64) -> Vec<u8> {
    let mut wire = Vec::with_capacity(9);
    wire.push(tag);
    wire.extend_from_slice(&epoch.to_be_bytes());
    wire
}

pub(crate) fn control_message(control: Control) -> Message {
    let wire = match control {
        Control::Offer(offer) => {
            let mut wire = Vec::with_capacity(65);
            wire.push(if offer.resync { OFFER_RESYNC } else { OFFER });
            wire.extend_from_slice(&offer.token);
            wire.extend_from_slice(offer.key.as_ref());
            wire
        }
        Control::Bootstrap(epoch) => epoch_message(BOOTSTRAP, epoch),
        Control::BootstrapAt { epoch, next } => {
            let mut wire = epoch_message(BOOTSTRAP_AT, epoch);
            wire.extend_from_slice(&next.to_be_bytes());
            wire
        }
        Control::RequestKeyframe(epoch) => epoch_message(REQUEST_KEYFRAME, epoch),
        Control::Decoded(epoch) => epoch_message(DECODED, epoch),
        Control::Commit(epoch) => epoch_message(COMMIT, epoch),
        Control::Sending(epoch) => epoch_message(SENDING, epoch),
        Control::IdleCapable(epoch) => epoch_message(IDLE_CAPABLE, epoch),
        Control::IdleCommit(epoch) => epoch_message(IDLE_COMMIT, epoch),
        Control::CommitAck(epoch) => epoch_message(COMMIT_ACK, epoch),
        Control::Resend(seq) => epoch_message(RESEND, seq),
        Control::ResendChunks(seq, indices) => {
            let mut wire = epoch_message(RESEND_CHUNKS, seq);
            for index in indices {
                wire.extend_from_slice(&index.to_be_bytes());
            }
            wire
        }
        Control::Stop => vec![STOP],
    };
    Message {
        union: Some(message::Union::Misc(Misc {
            union: Some(misc::Union::UdpMediaRelay(wire.into())),
            ..Default::default()
        })),
        ..Default::default()
    }
}

pub(crate) fn decode_control(wire: &[u8]) -> Option<Control> {
    match wire {
        [tag @ (OFFER | OFFER_RESYNC), rest @ ..] if rest.len() == 64 => {
            hbb_common::sodiumoxide::init().ok()?;
            Some(Control::Offer(Offer {
                token: rest[..32].try_into().ok()?,
                key: secretbox::Key::from_slice(&rest[32..])?,
                resync: *tag == OFFER_RESYNC,
            }))
        }
        [BOOTSTRAP_AT, rest @ ..] if rest.len() == 16 => Some(Control::BootstrapAt {
            epoch: u64::from_be_bytes(rest[..8].try_into().ok()?),
            next: u64::from_be_bytes(rest[8..].try_into().ok()?),
        }),
        [tag @ (BOOTSTRAP | DECODED | COMMIT | COMMIT_ACK | RESEND | REQUEST_KEYFRAME | SENDING | IDLE_CAPABLE | IDLE_COMMIT), rest @ ..] =>
        {
            let epoch = u64::from_be_bytes(rest.try_into().ok()?);
            match *tag {
                BOOTSTRAP => Some(Control::Bootstrap(epoch)),
                DECODED => Some(Control::Decoded(epoch)),
                COMMIT => Some(Control::Commit(epoch)),
                SENDING => Some(Control::Sending(epoch)),
                IDLE_CAPABLE => Some(Control::IdleCapable(epoch)),
                IDLE_COMMIT => Some(Control::IdleCommit(epoch)),
                COMMIT_ACK => Some(Control::CommitAck(epoch)),
                RESEND => Some(Control::Resend(epoch)),
                REQUEST_KEYFRAME => Some(Control::RequestKeyframe(epoch)),
                _ => None,
            }
        }
        [RESEND_CHUNKS, rest @ ..]
            if (10..=8 + MAX_REPAIR_CHUNKS * 2).contains(&rest.len()) && rest.len() % 2 == 0 =>
        {
            let seq = u64::from_be_bytes(rest[..8].try_into().ok()?);
            let indices: Vec<u16> = rest[8..]
                .chunks_exact(2)
                .map(|bytes| u16::from_be_bytes([bytes[0], bytes[1]]))
                .collect();
            valid_repair_indices(&indices, FRAME_MAX.div_ceil(CHUNK))
                .then_some(Control::ResendChunks(seq, indices))
        }
        [STOP] => Some(Control::Stop),
        _ => None,
    }
}

fn valid_repair_indices(indices: &[u16], count: usize) -> bool {
    !indices.is_empty()
        && indices.len() <= MAX_REPAIR_CHUNKS
        && indices.windows(2).all(|pair| pair[0] < pair[1])
        && indices
            .last()
            .is_some_and(|&last| usize::from(last) < count)
}

pub(crate) fn frame_meta(msg: &Message) -> Option<(i32, bool)> {
    let Some(message::Union::VideoFrame(frame)) = &msg.union else {
        return None;
    };
    use video_frame::Union::*;
    let encoded = match frame.union.as_ref()? {
        Vp8s(encoded) | Vp9s(encoded) | Av1s(encoded) | H264s(encoded) | H265s(encoded) => encoded,
        _ => return None,
    };
    Some((frame.display, encoded.frames.first()?.key))
}

pub(crate) fn frame_chunks(msg: &Message) -> Option<usize> {
    frame_meta(msg)?;
    Some((msg.compute_size() as usize).div_ceil(CHUNK))
}

pub(crate) enum Event {
    Frame(Bytes),
    Missing(u64),
    MissingChunks(u64, Vec<u16>),
    Recover,
    Closed,
}

#[derive(Default)]
struct Stats {
    started: Option<Instant>,
    last_report: Option<Instant>,
    frames_sent: u64,
    chunks_sent: u64,
    bytes_sent: u64,
    send_errors: u64,
    parity_sent: u64,
    parity_recovers: u64,
    resends: u64,
    repair_requests: u64,
    repair_completed: u64,
    resent_chunks: u64,
    frames_recv: u64,
    datagrams_recv: u64,
    chunks_recv: u64,
    bytes_recv: u64,
    gaps: u64,
    missing: u64,
    max_frame: usize,
    max_chunks: usize,
    min_send_space: Option<usize>,
}

impl Stats {
    fn note_sent(&mut self, bytes: usize, chunks: usize, space: usize) {
        self.frames_sent = self.frames_sent.saturating_add(1);
        self.chunks_sent = self.chunks_sent.saturating_add(chunks as u64);
        self.bytes_sent = self.bytes_sent.saturating_add(bytes as u64);
        self.max_frame = self.max_frame.max(bytes);
        self.max_chunks = self.max_chunks.max(chunks);
        self.min_send_space = Some(self.min_send_space.map_or(space, |min| min.min(space)));
    }

    fn note_send_error(&mut self) {
        self.send_errors = self.send_errors.saturating_add(1);
    }

    fn note_parity_sent(&mut self) {
        self.parity_sent = self.parity_sent.saturating_add(1);
    }

    fn note_resend(&mut self) {
        self.resends = self.resends.saturating_add(1);
    }

    fn note_datagram(&mut self, bytes: usize) {
        self.datagrams_recv = self.datagrams_recv.saturating_add(1);
        self.bytes_recv = self.bytes_recv.saturating_add(bytes as u64);
    }

    fn note_chunk(&mut self) {
        self.chunks_recv = self.chunks_recv.saturating_add(1);
    }

    fn note_frame(&mut self, bytes: usize) {
        self.frames_recv = self.frames_recv.saturating_add(1);
        self.max_frame = self.max_frame.max(bytes);
    }

    fn note_gap(&mut self, missing: usize) {
        self.gaps = self.gaps.saturating_add(1);
        self.missing = self.missing.saturating_add(missing as u64);
    }

    fn maybe_report(&mut self, role: Role, seq: u64) {
        let now = Instant::now();
        let Some(last) = self.last_report else {
            self.last_report = Some(now);
            return;
        };
        if now.duration_since(last) < Duration::from_secs(1) {
            return;
        }
        self.last_report = Some(now);
        self.report(role, seq, "window");
    }

    fn report_final(&self, role: Role, seq: u64) {
        self.report(role, seq, "final");
    }

    fn report(&self, role: Role, seq: u64, kind: &str) {
        let role = if role == Role::Host { "host" } else { "viewer" };
        let elapsed_ms = self
            .started
            .map(|started| started.elapsed().as_millis())
            .unwrap_or(0);
        log::info!(
            target: "deskbridge_udp_stats",
            "UDP media stats kind={kind} role={role} elapsed_ms={elapsed_ms} seq={seq} frames_sent={} chunks_sent={} bytes_sent={} send_errors={} parity_sent={} parity_recovers={} resends={} repair_requests={} repair_completed={} resent_chunks={} frames_recv={} datagrams_recv={} chunks_recv={} bytes_recv={} gaps={} missing={} max_frame={} max_chunks={} min_send_space={:?}",
            self.frames_sent,
            self.chunks_sent,
            self.bytes_sent,
            self.send_errors,
            self.parity_sent,
            self.parity_recovers,
            self.resends,
            self.repair_requests,
            self.repair_completed,
            self.resent_chunks,
            self.frames_recv,
            self.datagrams_recv,
            self.chunks_recv,
            self.bytes_recv,
            self.gaps,
            self.missing,
            self.max_frame,
            self.max_chunks,
            self.min_send_space
        );
    }
}

fn send_burst() -> (usize, u64) {
    static CONFIG: std::sync::OnceLock<(usize, u64)> = std::sync::OnceLock::new();
    *CONFIG.get_or_init(|| {
        let burst = std::env::var("DESKBRIDGE_UDP_SEND_BURST")
            .ok()
            .and_then(|value| value.parse().ok())
            .unwrap_or(0);
        let batch_ms = std::env::var("DESKBRIDGE_UDP_SEND_BATCH_MS")
            .ok()
            .and_then(|value| value.parse().ok())
            .unwrap_or(1);
        (burst, batch_ms)
    })
}

fn admission_enabled() -> bool {
    static ENABLED: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ENABLED.get_or_init(|| env::var("DESKBRIDGE_UDP_ADMISSION").as_deref() == Ok("1"))
}

// One wait per link per reassembly window, including frames drained after CommitAck.
// Do not reset at epoch changes: they can occur during the same congestion burst.
#[derive(Default)]
struct Admission {
    retry_after: Option<Instant>,
}

impl Admission {
    async fn wait(
        &mut self,
        required: usize,
        mut available: impl FnMut() -> Option<usize>,
    ) -> Option<usize> {
        let now = Instant::now();
        if required > BUFFER || self.retry_after.is_some_and(|at| now < at) {
            return None;
        }
        self.retry_after = Some(now + GAP_TIMEOUT);
        let end = now + Duration::from_millis(8);
        loop {
            let free = available()?;
            let at = Instant::now();
            if at >= end {
                return None;
            }
            if free >= required {
                return Some(free);
            }
            tokio::time::sleep_until(end.min(at + Duration::from_millis(1))).await;
        }
    }
}

fn chunk_parity() -> bool {
    static ENABLED: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ENABLED.get_or_init(|| std::env::var("DESKBRIDGE_UDP_PARITY").as_deref() == Ok("1"))
}

// A whole frame can be lost before the viewer sees any of its chunks. Keep the most recent
// frames so a resend request can put it back inside the same reassembly deadline.
const RETAIN_FRAMES: usize = 32;
const RETAIN_BYTES: usize = 4 * 1024 * 1024;

#[derive(Default)]
struct SentFrames {
    frames: std::collections::VecDeque<(u64, Bytes, bool)>,
    bytes: usize,
}

impl SentFrames {
    fn push(&mut self, seq: u64, frame: Bytes) {
        self.bytes = self.bytes.saturating_add(frame.len());
        self.frames.push_back((seq, frame, false));
        while self.frames.len() > RETAIN_FRAMES || self.bytes > RETAIN_BYTES {
            let Some((_, dropped, _)) = self.frames.pop_front() else {
                break;
            };
            self.bytes = self.bytes.saturating_sub(dropped.len());
        }
    }

    fn unrepaired_frame(&self, seq: u64) -> Option<Bytes> {
        self.frames
            .iter()
            .find(|(sent, _, repaired)| *sent == seq && !*repaired)
            .map(|(_, frame, _)| frame.clone())
    }

    fn claim_repair(&mut self, seq: u64, indices: Option<&[u16]>) -> Option<Bytes> {
        let (_, frame, repaired) = self.frames.iter_mut().find(|(sent, _, _)| *sent == seq)?;
        if *repaired
            || indices.is_some_and(|ids| !valid_repair_indices(ids, frame.len().div_ceil(CHUNK)))
        {
            return None;
        }
        *repaired = true;
        Some(frame.clone())
    }
}

pub(crate) struct Link {
    endpoint: Endpoint,
    conn: Connection,
    key: secretbox::Key,
    seq: u64,
    pub(crate) resync: bool,
    assembler: Assembler,
    sent: SentFrames,
    recovery_guard: Option<u64>,
    admission: Admission,
    // One outstanding repair per sequence: None for a whole frame, Some(requested_at) for
    // missing chunks. Adjacent gaps are requested together instead of waiting for the first.
    requested: std::collections::BTreeMap<u64, Option<Instant>>,
    role: Role,
    stats: Stats,
}

impl Link {
    pub(crate) fn begin_resync(&mut self, protect_first_frame: bool) -> u64 {
        // Keep the sequence strictly increasing under this media key. Old packets and
        // retransmissions belong to the reference chain that the receiver is replacing.
        self.sent = SentFrames::default();
        self.recovery_guard = protect_first_frame.then_some(self.seq);
        self.seq
    }

    pub(crate) fn reset_receiver(&mut self, next: u64) {
        self.assembler.next = next;
        self.assembler.frames.clear();
        self.requested.clear();
    }

    pub(crate) fn is_closed(&self) -> bool {
        self.conn.close_reason().is_some()
    }

    pub(crate) async fn send_video(&mut self, msg: &Message) -> ResultType<()> {
        if self.role != Role::Host
            || frame_meta(msg).is_none()
            || msg.compute_size() > FRAME_MAX as u64
        {
            bail!("unsupported UDP video frame");
        }
        let frame = msg.write_to_bytes()?;
        let count = frame.len().div_ceil(CHUNK);
        let parity = chunk_parity();
        let mut space = self.conn.datagram_send_buffer_space();
        let reserved = frame.len() + count * OVERHEAD + if parity { CHUNK + OVERHEAD } else { 0 };
        // Only original frames may wait, before allocating a sequence or sending any chunk.
        if space < reserved
            && admission_enabled()
            && count > 0
            && self.conn.max_datagram_size().unwrap_or(0) >= CHUNK + OVERHEAD
        {
            let start = Instant::now();
            let conn = &self.conn;
            let recovered = self
                .admission
                .wait(reserved, || {
                    conn.close_reason()
                        .is_none()
                        .then(|| conn.datagram_send_buffer_space())
                })
                .await;
            log::info!(target: "deskbridge_udp_stats",
                "UDP admission seq={} required={reserved} before={space} after={recovered:?} elapsed_us={}",
                self.seq, start.elapsed().as_micros());
            if let Some(free) = recovered {
                space = free;
            }
        }
        if count == 0
            || self.conn.max_datagram_size().unwrap_or(0) < CHUNK + OVERHEAD
            || space < reserved
        {
            self.stats.note_send_error();
            bail!("UDP media sender cannot enqueue a complete frame");
        }
        let (burst, batch_ms) = send_burst();
        let seq = self.seq;
        self.seq = seq.checked_add(1).context("UDP frame sequence exhausted")?;
        if burst > 0 && seq == 0 {
            log::info!(
                target: "deskbridge_udp_stats",
                "UDP media send pacing enabled burst={burst} batch_ms={batch_ms}"
            );
        }
        if parity && seq == 0 {
            log::info!(
                target: "deskbridge_udp_stats",
                "UDP media chunk parity enabled"
            );
        }
        let len = frame.len();
        self.send_frame(seq, &frame).await?;
        self.stats.note_sent(len, count, space);
        self.sent.push(seq, Bytes::from(frame));
        // Send a small repeat after the next frame's original packets. This gives the
        // receiver a second chance without waiting for its repair request or delaying
        // normal sends. A restart of the reference chain invalidates the guard.
        if self.recovery_guard.is_some_and(|first| first < seq) {
            if let Some(first) = self.recovery_guard.take() {
                self.repeat_recovery_frame(first);
            }
        }
        log::debug!(
            target: "deskbridge_udp_stats",
            "UDP media frame tx role=host seq={seq} chunks={count} bytes={len} send_space={space} result=ok"
        );
        self.stats.maybe_report(self.role, seq);
        Ok(())
    }

    fn repeat_recovery_frame(&mut self, seq: u64) {
        let Some(frame) = self.sent.unrepaired_frame(seq) else {
            return;
        };
        let count = frame.len().div_ceil(CHUNK);
        let required = frame.len() + count * OVERHEAD;
        if !(1..=RECOVERY_GUARD_MAX_CHUNKS).contains(&count)
            || self.conn.datagram_send_buffer_space() < BUFFER / 2 + required
            || self.conn.max_datagram_size().unwrap_or_default() < CHUNK + OVERHEAD
        {
            log::trace!(target: "deskbridge_udp_stats",
                "UDP recovery guard seq={seq} chunks={count} skipped=size_or_send_space");
            return;
        }
        // Use the original index, sequence and bytes. The viewer already discards duplicates.
        // Do not spend the viewer's repair allowance on this optional send.
        let sent = frame
            .chunks(CHUNK)
            .enumerate()
            .take_while(|(idx, chunk)| {
                self.conn
                    .send_datagram(seal_chunk(&self.key, seq, *idx, count, frame.len(), chunk))
                    .is_ok()
            })
            .count();
        log::trace!(target: "deskbridge_udp_stats",
            "UDP recovery guard seq={seq} chunks={count} repeated={sent}");
    }

    async fn send_frame(&mut self, seq: u64, frame: &[u8]) -> ResultType<()> {
        let count = frame.len().div_ceil(CHUNK);
        let parity = chunk_parity();
        let space = self.conn.datagram_send_buffer_space();
        let reserved = frame.len() + count * OVERHEAD + if parity { CHUNK + OVERHEAD } else { 0 };
        if count == 0
            || self.conn.max_datagram_size().unwrap_or(0) < CHUNK + OVERHEAD
            || space < reserved
        {
            self.stats.note_send_error();
            bail!("UDP media sender cannot enqueue a complete frame");
        }
        let (burst, batch_ms) = send_burst();
        for (idx, chunk) in frame.chunks(CHUNK).enumerate() {
            if let Err(err) =
                self.conn
                    .send_datagram(seal_chunk(&self.key, seq, idx, count, frame.len(), chunk))
            {
                self.stats.note_send_error();
                log::debug!(
                    target: "deskbridge_udp_stats",
                    "UDP media frame tx role=host seq={seq} chunks={count} bytes={} send_space={space} result=error",
                    frame.len()
                );
                return Err(err.into());
            }
            if burst > 0 && (idx + 1) % burst == 0 && idx + 1 < count {
                tokio::time::sleep(Duration::from_millis(batch_ms)).await;
            }
        }
        if parity {
            // One extra datagram per frame: a duplicate for single-chunk frames, otherwise
            // an XOR of all chunks padded to CHUNK, so one lost chunk can be rebuilt.
            let sent = if count == 1 {
                self.conn
                    .send_datagram(seal_chunk(&self.key, seq, 0, count, frame.len(), frame))
            } else {
                let mut parity = vec![0u8; CHUNK];
                for chunk in frame.chunks(CHUNK) {
                    for (out, byte) in parity.iter_mut().zip(chunk.iter()) {
                        *out ^= byte;
                    }
                }
                self.conn.send_datagram(seal_chunk(
                    &self.key,
                    seq,
                    count,
                    count,
                    frame.len(),
                    &parity,
                ))
            };
            if let Err(err) = sent {
                self.stats.note_send_error();
                log::debug!(
                    target: "deskbridge_udp_stats",
                    "UDP media frame tx role=host seq={seq} chunks={count} bytes={} send_space={space} result=error parity=1",
                    frame.len()
                );
                return Err(err.into());
            }
            self.stats.note_parity_sent();
        }
        Ok(())
    }

    // The viewer asks for a frame it never saw any chunk of. Resending it with the original
    // sequence keeps it inside the same reassembly window instead of waiting for a keyframe.
    pub(crate) async fn resend_video(&mut self, seq: u64) -> ResultType<bool> {
        if self.role != Role::Host {
            bail!("unsupported UDP video resend");
        }
        let Some(frame) = self.sent.claim_repair(seq, None) else {
            return Ok(false);
        };
        self.send_frame(seq, &frame).await?;
        self.stats.note_resend();
        log::debug!(
            target: "deskbridge_udp_stats",
            "UDP media frame tx role=host seq={seq} chunks={} bytes={} result=ok resend=1",
            frame.len().div_ceil(CHUNK),
            frame.len()
        );
        Ok(true)
    }

    pub(crate) fn resend_chunks(&mut self, seq: u64, indices: &[u16]) -> ResultType<bool> {
        if self.role != Role::Host {
            bail!("unsupported UDP video resend");
        }
        let Some(frame) = self.sent.claim_repair(seq, Some(indices)) else {
            return Ok(false);
        };
        let count = frame.len().div_ceil(CHUNK);
        let space = self.conn.datagram_send_buffer_space();
        let reserved: usize = indices
            .iter()
            .map(|&idx| CHUNK.min(frame.len() - usize::from(idx) * CHUNK) + OVERHEAD)
            .sum();
        if space < reserved || self.conn.max_datagram_size().unwrap_or(0) < CHUNK + OVERHEAD {
            bail!("UDP media sender cannot enqueue requested chunks");
        }
        for &idx in indices {
            let idx = usize::from(idx);
            let offset = idx * CHUNK;
            if let Err(err) = self.conn.send_datagram(seal_chunk(
                &self.key,
                seq,
                idx,
                count,
                frame.len(),
                &frame[offset..frame.len().min(offset + CHUNK)],
            )) {
                self.stats.note_send_error();
                return Err(err.into());
            }
            self.stats.resent_chunks = self.stats.resent_chunks.saturating_add(1);
        }
        log::trace!(target: "deskbridge_udp_stats", "UDP media resent requested chunks: seq={seq}, indices={indices:?}");
        Ok(true)
    }

    pub(crate) async fn next_event(&mut self) -> Event {
        if self.role != Role::Viewer {
            return Event::Closed;
        }
        loop {
            if let Some(frame) = self.assembler.take_ready() {
                let len = frame.len();
                let completed = self.assembler.next.saturating_sub(1);
                if let Some(requested_at) = self.requested.remove(&completed) {
                    if let Some(requested_at) = requested_at {
                        self.stats.repair_completed =
                            self.stats.repair_completed.saturating_add(1);
                        let elapsed = requested_at.elapsed().as_micros();
                        log::trace!(target: "deskbridge_udp_stats", "UDP media frame completed after chunk request: seq={completed}, elapsed_us={elapsed}");
                    } else {
                        log::info!(
                            "UDP media relay whole frame completed after a gap: seq={completed}"
                        );
                    }
                }
                self.stats.parity_recovers = self.assembler.parity_recovers;
                self.stats.note_frame(len);
                self.stats.maybe_report(self.role, self.assembler.next);
                return Event::Frame(frame);
            }
            let now = Instant::now();
            let deadline = self
                .assembler
                .deadline()
                .filter(|&deadline| deadline > now);
            let mut repair_at = None;
            if deadline.is_some() && self.requested.len() < MAX_OUTSTANDING_REPAIRS {
                // Adjacent holes are requested in the same pass: waiting for the first frame
                // to arrive leaves the second one less than a round trip before the deadline.
                if let Some(seq) = self
                    .assembler
                    .whole_missing_all()
                    .into_iter()
                    .find(|seq| !self.requested.contains_key(seq))
                {
                    self.requested.insert(seq, None);
                    self.stats.repair_requests = self.stats.repair_requests.saturating_add(1);
                    log::trace!(target: "deskbridge_udp_stats", "UDP media requesting whole frame: seq={seq}, remaining_us={}", deadline.map_or(0, |deadline| deadline.duration_since(now).as_micros()));
                    self.stats.maybe_report(self.role, seq);
                    return Event::Missing(seq);
                }
                for (seq, at) in self.assembler.pending_chunk_repairs() {
                    if self.requested.contains_key(&seq) {
                        continue;
                    }
                    if at > now {
                        repair_at = Some(repair_at.map_or(at, |cur: Instant| cur.min(at)));
                        continue;
                    }
                    let indices = self.assembler.missing_indices(seq);
                    self.requested.insert(seq, Some(now));
                    self.stats.repair_requests = self.stats.repair_requests.saturating_add(1);
                    log::trace!(target: "deskbridge_udp_stats", "UDP media requesting missing chunks: seq={seq}, indices={indices:?}, remaining_us={}", deadline.map_or(0, |deadline| deadline.duration_since(now).as_micros()));
                    self.stats.maybe_report(self.role, seq);
                    return Event::MissingChunks(seq, indices);
                }
            }
            let incoming = match self.assembler.deadline() {
                Some(deadline) => tokio::select! {
                    biased;
                    _ = tokio::time::sleep_until(deadline) => {
                        let (next, pending, missing, detail) = self.assembler.gap_info();
                        if let Some((gap_seq, first_missing, received, total)) = detail {
                            log::info!(
                                "UDP media relay reassembly gap: next_seq={next}, gap_seq={gap_seq}, first_missing_idx={first_missing}, received_chunks={received}/{total}, pending_frames={pending}, missing_chunks={missing}"
                            );
                        } else {
                            log::info!(
                                "UDP media relay reassembly gap: next_seq={next}, pending_frames={pending}, missing_chunks={missing}"
                            );
                        }
                        self.stats.note_gap(missing);
                        self.stats.maybe_report(self.role, next);
                        self.assembler.recover();
                        self.requested.clear();
                        return Event::Recover;
                    }
                    _ = async {
                        if let Some(at) = repair_at {
                            tokio::time::sleep_until(at).await;
                        } else {
                            std::future::pending::<()>().await;
                        }
                    } => continue,
                    data = self.conn.read_datagram() => data,
                },
                None => self.conn.read_datagram().await,
            };
            let Ok(data) = incoming else {
                return Event::Closed;
            };
            self.stats.note_datagram(data.len());
            if let Some(chunk) = open_chunk(&self.key, &data) {
                if chunk.idx != chunk.count {
                    self.stats.note_chunk();
                }
                let seq = chunk.seq;
                let expected = self.assembler.next;
                if self.assembler.add(chunk) {
                    log::info!(
                        "UDP media relay reassembly jumped from next_seq={expected} to seq={seq}"
                    );
                    self.stats.note_gap(0);
                    self.stats.maybe_report(self.role, seq);
                    self.requested.clear();
                    return Event::Recover;
                }
                self.stats.parity_recovers = self.assembler.parity_recovers;
            }
            self.stats.maybe_report(self.role, self.assembler.next);
        }
    }
}

impl Drop for Link {
    fn drop(&mut self) {
        self.stats.report_final(self.role, self.seq);
        let q = self.conn.stats();
        let role = if self.role == Role::Host {
            "host"
        } else {
            "viewer"
        };
        log::info!(
            target: "deskbridge_udp_stats",
            "UDP media quinn role={role} rtt_ms={} cwnd={} sent_packets={} lost_packets={} lost_bytes={} congestion_events={} current_mtu={} udp_tx_datagrams={} udp_tx_bytes={} udp_rx_datagrams={} udp_rx_bytes={}",
            q.path.rtt.as_millis(),
            q.path.cwnd,
            q.path.sent_packets,
            q.path.lost_packets,
            q.path.lost_bytes,
            q.path.congestion_events,
            q.path.current_mtu,
            q.udp_tx.datagrams,
            q.udp_tx.bytes,
            q.udp_rx.datagrams,
            q.udp_rx.bytes
        );
        self.endpoint.close(0u32.into(), b"media ended");
    }
}

fn nonce(header: &[u8]) -> secretbox::Nonce {
    let mut bytes = [0; secretbox::NONCEBYTES];
    // All header bytes are bound into the nonce. A fresh offer key isolates sessions.
    bytes[..HEADER].copy_from_slice(header);
    secretbox::Nonce(bytes)
}

fn seal_chunk(
    key: &secretbox::Key,
    seq: u64,
    idx: usize,
    count: usize,
    length: usize,
    data: &[u8],
) -> Bytes {
    let mut wire = BytesMut::with_capacity(data.len() + OVERHEAD);
    wire.put_u64(seq);
    wire.put_u16(idx as u16);
    wire.put_u16(count as u16);
    wire.put_u32(length as u32);
    let payload = secretbox::seal(data, &nonce(&wire), key);
    wire.extend_from_slice(&payload);
    wire.freeze()
}

struct Chunk {
    seq: u64,
    idx: usize,
    count: usize,
    length: usize,
    data: Vec<u8>,
}

fn open_chunk(key: &secretbox::Key, wire: &[u8]) -> Option<Chunk> {
    if wire.len() <= OVERHEAD || wire.len() > CHUNK + OVERHEAD {
        return None;
    }
    let seq = u64::from_be_bytes(wire[..8].try_into().ok()?);
    let idx = u16::from_be_bytes(wire[8..10].try_into().ok()?) as usize;
    let count = u16::from_be_bytes(wire[10..12].try_into().ok()?) as usize;
    let length = u32::from_be_bytes(wire[12..16].try_into().ok()?) as usize;
    if length > FRAME_MAX || count != length.div_ceil(CHUNK) || idx > count {
        return None;
    }
    let expected = if idx == count {
        // The parity chunk is only defined for multi-chunk frames and is padded to CHUNK.
        if count < 2 {
            return None;
        }
        CHUNK
    } else {
        CHUNK.min(length - idx * CHUNK)
    };
    if wire.len() - OVERHEAD != expected {
        return None;
    }
    let data = secretbox::open(&wire[HEADER..], &nonce(&wire[..HEADER]), key).ok()?;
    Some(Chunk {
        seq,
        idx,
        count,
        length,
        data,
    })
}

struct Partial {
    chunks: Vec<Option<Vec<u8>>>,
    parity: Option<Vec<u8>>,
    missing: usize,
    length: usize,
    deadline: Instant,
    repair_at: Instant,
}

#[derive(Default)]
struct Assembler {
    next: u64,
    frames: BTreeMap<u64, Partial>,
    parity_recovers: u64,
}

impl Assembler {
    /// Returns true once a jump makes the existing decoder state unusable.
    fn add(&mut self, chunk: Chunk) -> bool {
        if chunk.seq < self.next {
            return false;
        }
        let jumped = chunk.seq - self.next >= WINDOW;
        if jumped {
            self.next = chunk.seq;
            self.frames.clear();
        }
        let partial = self.frames.entry(chunk.seq).or_insert_with(|| Partial {
            chunks: vec![None; chunk.count],
            parity: None,
            missing: chunk.count,
            length: chunk.length,
            deadline: Instant::now() + GAP_TIMEOUT,
            repair_at: Instant::now() + REORDER_GRACE,
        });
        if partial.length != chunk.length {
            return jumped;
        }
        if chunk.idx == chunk.count {
            if partial.parity.is_none() {
                partial.parity = Some(chunk.data);
            }
        } else if partial.chunks[chunk.idx].is_none() {
            partial.chunks[chunk.idx] = Some(chunk.data);
            partial.missing -= 1;
            partial.repair_at = Instant::now() + REORDER_GRACE;
        }
        jumped
    }

    fn deadline(&self) -> Option<Instant> {
        self.frames.values().map(|partial| partial.deadline).min()
    }

    fn recover(&mut self) {
        if let Some((&last, _)) = self.frames.last_key_value() {
            self.next = last.saturating_add(1);
        }
        self.frames.clear();
    }

    fn whole_missing_all(&self) -> Vec<u64> {
        let Some((&last, _)) = self.frames.last_key_value() else {
            return Vec::new();
        };
        (self.next..last)
            .filter(|seq| !self.frames.contains_key(seq))
            .collect()
    }

    fn pending_chunk_repairs(&self) -> Vec<(u64, Instant)> {
        self.frames
            .iter()
            .filter(|(_, partial)| (1..=MAX_REPAIR_CHUNKS).contains(&partial.missing))
            .map(|(&seq, partial)| (seq, partial.repair_at))
            .collect()
    }

    fn missing_indices(&self, seq: u64) -> Vec<u16> {
        self.frames
            .get(&seq)
            .map_or_else(Vec::new, |partial| {
                partial
                    .chunks
                    .iter()
                    .enumerate()
                    .filter_map(|(idx, chunk)| chunk.is_none().then_some(idx as u16))
                    .collect()
            })
    }

    fn recover_info(&self) -> (u64, usize, usize) {
        (
            self.next,
            self.frames.len(),
            self.frames.values().map(|partial| partial.missing).sum(),
        )
    }

    fn gap_info(&self) -> (u64, usize, usize, Option<(u64, usize, usize, usize)>) {
        let oldest = self
            .frames
            .iter()
            .min_by_key(|(_, partial)| partial.deadline);
        let detail = oldest.map(|(&seq, partial)| {
            let first_missing = partial
                .chunks
                .iter()
                .position(|chunk| chunk.is_none())
                .unwrap_or(usize::MAX);
            (
                seq,
                first_missing,
                partial.chunks.len() - partial.missing,
                partial.chunks.len(),
            )
        });
        (
            self.next,
            self.frames.len(),
            self.frames.values().map(|partial| partial.missing).sum(),
            detail,
        )
    }

    fn take_ready(&mut self) -> Option<Bytes> {
        let next = self.next;
        let partial = self.frames.get_mut(&next)?;
        if partial.missing == 1 {
            if let Some(parity) = partial.parity.take() {
                if let Some(idx) = partial.chunks.iter().position(|chunk| chunk.is_none()) {
                    let mut recovered = parity;
                    for chunk in partial.chunks.iter().flatten() {
                        for (out, byte) in recovered.iter_mut().zip(chunk.iter()) {
                            *out ^= byte;
                        }
                    }
                    let expected = CHUNK.min(partial.length - idx * CHUNK);
                    if recovered.len() >= expected {
                        recovered.truncate(expected);
                        partial.chunks[idx] = Some(recovered);
                        partial.missing = 0;
                        self.parity_recovers = self.parity_recovers.saturating_add(1);
                        log::info!(
                            "UDP media relay recovered a missing chunk from parity: seq={next}, idx={idx}"
                        );
                    }
                }
            }
        }
        if partial.missing != 0 {
            return None;
        }
        let partial = self.frames.remove(&next)?;
        self.next = next.saturating_add(1);
        let mut result = BytesMut::with_capacity(partial.length);
        for chunk in partial.chunks {
            result.extend_from_slice(&chunk?);
        }
        Some(result.freeze())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base::message_proto::{EncodedVideoFrame, EncodedVideoFrames, VideoFrame};

    #[tokio::test(start_paused = true)]
    async fn udp_admission_drains_once_per_window() {
        let mut gate = Admission::default();
        let start = Instant::now();
        let capacity = || {
            Some(if start.elapsed() >= Duration::from_millis(4) {
                40_000
            } else {
                32_506
            })
        };
        assert_eq!(gate.wait(40_000, capacity).await, Some(40_000));
        assert_eq!(start.elapsed(), Duration::from_millis(4));
        for _ in 0..31 {
            assert_eq!(gate.wait(40_000, || panic!()).await, None);
        }
        tokio::time::advance(GAP_TIMEOUT - start.elapsed()).await;
        let again = Instant::now();
        let late = || {
            Some(if again.elapsed() >= Duration::from_millis(8) {
                40_000
            } else {
                32_506
            })
        };
        assert_eq!(gate.wait(40_000, late).await, None);
        assert_eq!(again.elapsed(), Duration::from_millis(8));
    }

    #[tokio::test(start_paused = true)]
    async fn udp_admission_rejects_impossible_closed_and_stalled() {
        let mut gate = Admission::default();
        assert_eq!(gate.wait(BUFFER + 1, || panic!()).await, None);
        assert_eq!(gate.wait(40_000, || None).await, None);
        let mut stalled = Admission::default();
        let start = Instant::now();
        assert_eq!(stalled.wait(40_000, || Some(32_506)).await, None);
        assert_eq!(start.elapsed(), Duration::from_millis(8));
    }

    fn test_frame(size: usize, key: bool) -> Message {
        Message {
            union: Some(message::Union::VideoFrame(VideoFrame {
                display: 0,
                union: Some(video_frame::Union::H265s(EncodedVideoFrames {
                    frames: vec![EncodedVideoFrame {
                        data: vec![0x57; size].into(),
                        key,
                        ..Default::default()
                    }],
                    ..Default::default()
                })),
                ..Default::default()
            })),
            ..Default::default()
        }
    }

    fn packet(key: &secretbox::Key, seq: u64, idx: usize, frame: &[u8]) -> Bytes {
        let start = idx * CHUNK;
        seal_chunk(
            key,
            seq,
            idx,
            frame.len().div_ceil(CHUNK),
            frame.len(),
            &frame[start..(start + CHUNK).min(frame.len())],
        )
    }

    fn parity_packet(key: &secretbox::Key, seq: u64, frame: &[u8]) -> Bytes {
        let count = frame.len().div_ceil(CHUNK);
        let mut parity = vec![0u8; CHUNK];
        for (offset, byte) in frame.iter().enumerate() {
            parity[offset % CHUNK] ^= byte;
        }
        seal_chunk(key, seq, count, count, frame.len(), &parity)
    }

    #[test]
    fn rebuilds_one_missing_chunk_from_the_parity_chunk() {
        let offer = Offer::new().unwrap();
        let frame: Vec<u8> = (0..(CHUNK * 2 + 37)).map(|i| (i % 251) as u8).collect();
        let count = frame.len().div_ceil(CHUNK);
        assert!(count > 2);

        for missing in [0, count - 1] {
            let mut assembler = Assembler::default();
            for idx in 0..count {
                if idx != missing {
                    assembler
                        .add(open_chunk(&offer.key, &packet(&offer.key, 0, idx, &frame)).unwrap());
                }
            }
            assert!(assembler.take_ready().is_none());
            assembler.add(open_chunk(&offer.key, &parity_packet(&offer.key, 0, &frame)).unwrap());
            assert_eq!(assembler.take_ready().unwrap(), frame);
            assert_eq!(assembler.parity_recovers, 1);
        }

        let mut assembler = Assembler::default();
        for idx in 2..count {
            assembler.add(open_chunk(&offer.key, &packet(&offer.key, 0, idx, &frame)).unwrap());
        }
        assembler.add(open_chunk(&offer.key, &parity_packet(&offer.key, 0, &frame)).unwrap());
        assert!(
            assembler.take_ready().is_none(),
            "parity rebuilds one chunk, not two"
        );
    }

    #[test]
    fn detects_a_whole_missing_frame_and_retains_recent_frames_for_resend() {
        let offer = Offer::new().unwrap();
        let frame = vec![9u8; CHUNK + 11];
        let mut assembler = Assembler::default();
        assert!(assembler.whole_missing_all().is_empty());
        assembler.add(open_chunk(&offer.key, &packet(&offer.key, 1, 0, &frame)).unwrap());
        assert_eq!(assembler.whole_missing_all(), vec![0]);
        assembler.add(open_chunk(&offer.key, &packet(&offer.key, 3, 0, &frame)).unwrap());
        assert_eq!(
            assembler.whole_missing_all(),
            vec![0, 2],
            "adjacent gaps are reported together"
        );
        assembler.add(open_chunk(&offer.key, &packet(&offer.key, 0, 0, &frame)).unwrap());
        assert_eq!(assembler.whole_missing_all(), vec![2]);

        let mut sent = SentFrames::default();
        for seq in 0..RETAIN_FRAMES as u64 + 4 {
            sent.push(seq, Bytes::from_static(b"frame"));
        }
        assert!(sent.claim_repair(RETAIN_FRAMES as u64 + 3, None).is_some());
        assert!(
            sent.claim_repair(3, None).is_none(),
            "only the newest frames stay retained"
        );
        assert!(sent.frames.len() <= RETAIN_FRAMES);

        let mut sent = SentFrames::default();
        sent.push(0, Bytes::from(vec![0; RETAIN_BYTES + 1]));
        assert!(sent.frames.is_empty(), "byte cap drops the oversized frame");
        assert_eq!(sent.bytes, 0);
    }

    #[test]
    fn old_control_messages_cannot_start_or_stop_reliable_bootstrap() {
        let mut old_offer = [0; 65];
        old_offer[0] = 1;
        assert!(decode_control(&old_offer).is_none());
        for old in [2, 3, 4] {
            assert!(decode_control(&[old]).is_none());
        }
    }

    #[test]
    fn control_messages_preserve_the_exact_bootstrap_epoch() {
        fn round_trip(control: Control) -> Option<Control> {
            let Some(message::Union::Misc(misc)) = control_message(control).union else {
                return None;
            };
            let Some(misc::Union::UdpMediaRelay(bytes)) = misc.union else {
                return None;
            };
            decode_control(&bytes)
        }
        let epoch = 0x0102_0304_0506_0708;
        assert!(
            matches!(round_trip(Control::Bootstrap(epoch)), Some(Control::Bootstrap(id)) if id == epoch)
        );
        assert!(
            matches!(round_trip(Control::Decoded(epoch)), Some(Control::Decoded(id)) if id == epoch)
        );
        assert!(
            matches!(round_trip(Control::Commit(epoch)), Some(Control::Commit(id)) if id == epoch)
        );
        assert!(
            matches!(round_trip(Control::CommitAck(epoch)), Some(Control::CommitAck(id)) if id == epoch)
        );
        assert!(
            matches!(round_trip(Control::Resend(epoch)), Some(Control::Resend(id)) if id == epoch)
        );
        for (tag, control) in [(16, Control::Sending(epoch)), (17, Control::IdleCapable(epoch)), (18, Control::IdleCommit(epoch))] {
            let decoded = round_trip(control);
            assert!(matches!((tag, decoded),
                (16, Some(Control::Sending(e))) | (17, Some(Control::IdleCapable(e))) |
                (18, Some(Control::IdleCommit(e))) if e == epoch));
            assert!(decode_control(&[tag; 8]).is_none());
            assert!(decode_control(&[tag; 10]).is_none());
        }
        assert!(matches!(round_trip(Control::Stop), Some(Control::Stop)));
        assert!(matches!(
            round_trip(Control::Offer(Offer::new().unwrap())),
            Some(Control::Offer(_))
        ));
        assert!(decode_control(&[DECODED; 8]).is_none());
        assert!(decode_control(&[DECODED; 10]).is_none());
    }

    #[test]
    fn selective_repair_wire_and_cache_enforce_bounds() {
        let payload = |seq, ids: &[u16]| {
            let mut bytes = epoch_message(RESEND_CHUNKS, seq);
            for &idx in ids {
                bytes.extend(idx.to_be_bytes());
            }
            bytes
        };
        let seq = u64::MAX - 3;
        let Message {
            union:
                Some(message::Union::Misc(Misc {
                    union: Some(misc::Union::UdpMediaRelay(wire)),
                    ..
                })),
            ..
        } = control_message(Control::ResendChunks(seq, vec![1, 3]))
        else {
            panic!("missing selective repair control message");
        };
        assert!(
            matches!(decode_control(&wire), Some(Control::ResendChunks(id, ids)) if id == seq && ids == [1, 3])
        );
        for invalid in [
            &[][..],
            &[1, 1],
            &[3, 1],
            &[u16::MAX],
            &[0; MAX_REPAIR_CHUNKS + 1],
        ] {
            assert!(decode_control(&payload(seq, invalid)).is_none());
        }
        let mut truncated = payload(seq, &[1, 3]);
        truncated.pop();
        assert!(decode_control(&truncated).is_none());

        let mut sent = SentFrames::default();
        sent.push(seq, Bytes::from(vec![0; CHUNK * 3 + 8]));
        assert!(sent.claim_repair(seq, Some(&[1, 4])).is_none());
        assert!(sent.claim_repair(seq, Some(&[1, 3])).is_some());
        assert!(sent.claim_repair(seq, Some(&[2])).is_none());
        assert!(sent.claim_repair(seq, None).is_none());
    }

    #[test]
    fn rejects_modified_headers_payloads_and_wrong_media_key() {
        let offer = Offer::new().unwrap();
        let other = Offer::new().unwrap();
        let wire = packet(&offer.key, 0, 0, &[7; CHUNK + 3]);
        assert!(open_chunk(&offer.key, &wire).is_some());
        assert!(open_chunk(&other.key, &wire).is_none());
        for i in [7, 9, 11, 15, HEADER, wire.len() - 1] {
            let mut changed = wire.to_vec();
            changed[i] ^= 1;
            assert!(open_chunk(&offer.key, &changed).is_none());
        }
    }

    #[test]
    fn orders_frames_and_never_releases_partial_data_or_stale_fragments() {
        let offer = Offer::new().unwrap();
        let mut assembler = Assembler::default();
        let first = vec![1; CHUNK + 7];
        let second = vec![2; CHUNK + 4];
        let add = |assembler: &mut Assembler, seq, idx, frame| {
            assembler.add(open_chunk(&offer.key, &packet(&offer.key, seq, idx, frame)).unwrap())
        };
        add(&mut assembler, 1, 1, &second);
        add(&mut assembler, 1, 0, &second);
        assert!(assembler.take_ready().is_none());
        add(&mut assembler, 0, 1, &first);
        add(&mut assembler, 0, 1, &first);
        assert!(assembler.take_ready().is_none());
        add(&mut assembler, 0, 0, &first);
        assert_eq!(assembler.take_ready().unwrap(), first);
        assert_eq!(assembler.take_ready().unwrap(), second);
        add(&mut assembler, 2, 1, &first);
        assert!(assembler.deadline().is_some());
        assembler.recover();
        add(&mut assembler, 2, 0, &first);
        assert!(assembler.deadline().is_none());
        assert!(assembler.take_ready().is_none());
        assert!(add(&mut assembler, 3 + WINDOW, 0, &[3; 30]));
        assert_eq!(assembler.take_ready().unwrap(), &[3; 30][..]);
    }

    #[test]
    fn test_udp_resync_wire_carries_exact_epoch_and_next_sequence() {
        let bytes = epoch_message(REQUEST_KEYFRAME, 17);
        assert!(matches!(
            decode_control(&bytes),
            Some(Control::RequestKeyframe(17))
        ));
        let mut marker = epoch_message(BOOTSTRAP_AT, 18);
        marker.extend_from_slice(&41u64.to_be_bytes());
        assert!(matches!(
            decode_control(&marker),
            Some(Control::BootstrapAt {
                epoch: 18,
                next: 41
            })
        ));
        assert!(decode_control(&marker[..16]).is_none());
        let mut offer = Offer::new().unwrap();
        offer.resync = true;
        let msg = control_message(Control::Offer(offer));
        let Some(message::Union::Misc(Misc {
            union: Some(misc::Union::UdpMediaRelay(bytes)),
            ..
        })) = msg.union
        else {
            panic!("expected a pilot offer");
        };
        assert_eq!(bytes[0], OFFER_RESYNC);
        assert!(matches!(decode_control(&bytes), Some(Control::Offer(offer)) if offer.resync));
    }

    #[ignore = "requires isolated loopback relay and explicit admission setting"]
    #[tokio::test]
    async fn real_relay_admission_pressure() {
        let config = Config::load().unwrap();
        assert!(config.address.ip().is_loopback());
        let offer = Offer::new().unwrap();
        let (host, viewer) = tokio::join!(
            config.open(&offer, Role::Host),
            config.open(&offer, Role::Viewer)
        );
        let mut host = host.unwrap();
        let _viewer = viewer.unwrap();
        // No yield on this single-thread runtime until admission waits. Fill the
        // actual Quinn queue, then require slightly more than the remaining room.
        host.send_video(&test_frame(700_000, false)).await.unwrap();
        host.send_video(&test_frame(280_000, false)).await.unwrap();
        let free = host.conn.datagram_send_buffer_space();
        assert!(free > 0 && free < 80_000);
        let frame = test_frame(free + 2_000, false);
        let seq = host.seq;
        let start = Instant::now();
        let result = host.send_video(&frame).await;
        println!("pressure enabled={} free={free} accepted={} elapsed_us={}",
            admission_enabled(), result.is_ok(), start.elapsed().as_micros());
        assert_eq!(host.seq, seq + u64::from(result.is_ok()));
        assert_eq!(host.admission.retry_after.is_some(), admission_enabled());
        if !admission_enabled() {
            assert!(result.is_err());
        }
    }

    #[ignore = "requires a separate loopback pilot relay and opt-in environment"]
    #[tokio::test]
    async fn real_relay_transfers_video_recovers_from_a_missing_frame_and_reports_close() {
        let config = Config::load().unwrap();
        assert!(config.address.ip().is_loopback());
        let offer = Offer::new().unwrap();
        let (host, viewer) = tokio::join!(
            config.open(&offer, Role::Host),
            config.open(&offer, Role::Viewer)
        );
        let mut host = host.unwrap();
        let mut viewer = viewer.unwrap();
        let frame = test_frame(16 * 1024, true);
        host.send_video(&frame).await.unwrap();
        let Event::Frame(bytes) = tokio::time::timeout(Duration::from_secs(3), viewer.next_event())
            .await
            .unwrap()
        else {
            panic!("expected complete video");
        };
        let received = Message::parse_from_bytes(&bytes).unwrap();
        assert_eq!(received, frame);
        assert_eq!(frame_meta(&received), Some((0, true)));
        // Keep a whole frame in the cache but skip the first send.
        let lost = test_frame(2 * 1024, false);
        host.sent.push(1, lost.write_to_bytes().unwrap().into());
        host.seq += 1;
        let following = test_frame(4 * 1024, false);
        host.send_video(&following).await.unwrap();
        assert!(matches!(viewer.next_event().await, Event::Missing(1)));
        assert!(host.resend_video(1).await.unwrap());
        for expected in [&lost, &following] {
            let Event::Frame(bytes) = viewer.next_event().await else {
                panic!("expected whole-frame repair and in-order delivery");
            };
            assert_eq!(&Message::parse_from_bytes(&bytes).unwrap(), expected);
        }

        // Drop two original data chunks from the same frame, leaving XOR insufficient.
        let partial = test_frame(3800, false);
        let encoded = partial.write_to_bytes().unwrap();
        assert_eq!(encoded.len().div_ceil(CHUNK), 4);
        host.sent.push(3, Bytes::copy_from_slice(&encoded));
        for idx in [0, 3] {
            host.conn
                .send_datagram(packet(&host.key, 3, idx, &encoded))
                .unwrap();
        }
        host.conn
            .send_datagram(parity_packet(&host.key, 3, &encoded))
            .unwrap();
        host.seq += 1;
        let Event::MissingChunks(3, indices) = viewer.next_event().await else {
            panic!("expected a repair request before the 85 ms deadline");
        };
        assert_eq!(indices, [1, 2]);
        assert!(host.resend_chunks(3, &indices).unwrap());
        assert!(!host.resend_chunks(3, &indices).unwrap());
        assert_eq!(host.stats.resent_chunks, 2);
        let Event::Frame(bytes) = viewer.next_event().await else {
            panic!("expected complete selectively repaired frame");
        };
        assert_eq!(Message::parse_from_bytes(&bytes).unwrap(), partial);
        assert_eq!(viewer.stats.repair_completed, 1);

        // Leave a partial frame unrepaired and verify the original fallback deadline.
        host.conn
            .send_datagram(packet(&host.key, 4, 0, &encoded))
            .unwrap();
        host.seq += 1;
        host.send_video(&following).await.unwrap();
        assert!(matches!(
            viewer.next_event().await,
            Event::MissingChunks(4, _)
        ));
        assert!(matches!(viewer.next_event().await, Event::Recover));
        // Model the control stream sending BootstrapAt, its reliable keyframe, and Commit.
        // Sequence 6 is the next unused nonce on this still-open QUIC connection.
        let next = host.begin_resync(true);
        assert_eq!(next, 6);
        assert!(!host.resend_video(3).await.unwrap());
        viewer.reset_receiver(next);
        host.conn
            .send_datagram(packet(&host.key, 4, 1, &encoded))
            .unwrap();
        // The first frame of the new epoch loses two original chunks. A proactive repeat
        // after the next frame must repair it without asking the host to resend anything.
        host.sent.push(next, Bytes::copy_from_slice(&encoded));
        for idx in [0, 3] {
            host.conn
                .send_datagram(packet(&host.key, next, idx, &encoded))
                .unwrap();
        }
        host.seq += 1;
        host.send_video(&following).await.unwrap();
        for expected in [&partial, &following] {
            let bytes = tokio::time::timeout(Duration::from_secs(3), async {
                loop {
                    match viewer.next_event().await {
                        Event::Frame(bytes) => break bytes,
                        Event::Missing(_) | Event::MissingChunks(_, _) => continue,
                        _ => panic!("expected the new reference chain to recover without a repair request"),
                    }
                }
            })
            .await
            .unwrap();
            assert_eq!(&Message::parse_from_bytes(&bytes).unwrap(), expected);
        }
        drop(host);
        assert!(matches!(
            tokio::time::timeout(Duration::from_secs(3), viewer.next_event())
                .await
                .unwrap(),
            Event::Closed
        ));
    }
}
