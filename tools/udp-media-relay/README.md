# UDP media relay pilot

This standalone Rust workspace runs a bounded QUIC DATAGRAM relay for paired
DeskBridge media sessions. It listens on `127.0.0.1:4433` by default. Set
`--bind` explicitly to another address when that is intended; the relay does
not configure firewall rules or publish itself.

## Build and run

The workspace targets stable Rust and can be built independently from the
RustDesk workspace:

```powershell
$env:DESKBRIDGE_UDP_ACCESS_KEY = '64 hex characters representing 32 random bytes'
cargo run --release -- --cert-der .\relay-cert.der --key-pkcs8-der .\relay-key.der
```

The certificate is a DER X.509 certificate and the private key is DER PKCS#8.
Keep the key and access secret private. The command line accepts `--bind`,
`--max-connections` (default 256), and `--pair-timeout-secs` (default 15).
Connections also have a 30 second QUIC idle timeout. There are no external
service dependencies.

## Wire contract

Clients negotiate the exact ALPN bytes `deskbridge-media/1`. A client opens its
first bidirectional stream and writes this fixed record, then sends FIN:

| Offset | Size | Value |
| --- | ---: | --- |
| 0 | 4 | ASCII `DBM1` |
| 4 | 1 | Role: `1` host/video sender, `2` viewer/receiver |
| 5 | 32 | Shared access secret, same raw bytes as the 64-character hex environment value |
| 37 | 32 | Random pairing token, equal for the host and its viewer |

The relay rejects records with a bad length, magic, secret, or role. Once one
host and one viewer with the same token are present, it writes exactly one byte
`1` on that same bidirectional stream and sends FIN. Pairing expires after the
configured timeout. Duplicate roles and reuse of an active token are rejected.

After that reply, only the host's QUIC DATAGRAM payloads are forwarded to the
viewer. Viewer datagrams are never forwarded, and payloads are not acknowledged
or retransmitted by the relay. DATAGRAM delivery follows QUIC's unreliable,
unordered semantics. Each payload is limited to 1200 bytes. A disconnected
peer closes its paired connection. Authentication failures and connection
errors are logged without secrets, tokens, payloads, or peer addresses.
