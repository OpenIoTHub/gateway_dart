# gateway_dart

[简体中文](README.zh-CN.md)

Dart implementation of the OpenIoTHub gateway, feature-aligned with gateway-go and compatible on the wire protocol.

## Features

gateway_dart is a NAT traversal gateway. It runs continuously on the LAN, connects to the OpenIoTHub server with a JWT token, accepts remote access requests, and forwards traffic to local services.

### Implemented features

| Feature | Status | Description |
|------|------|------|
| TCP forwarding | ✅ | `net.DialTimeout` 30s |
| TLS/STCP forwarding | ✅ | `SecureSocket.connect` |
| UDP forwarding | ✅ | `RawDatagramSocket` |
| WebSocket forwarding | ✅ | `WebSocket.connect` |
| WSS forwarding | ✅ | reuses WS (wss:// turns on TLS automatically) |
| SSH forwarding | ⚠️ | TCP forwarding mode (no PTY) |
| yamux multiplexing | ✅ | compatible with go-yamux |
| msgio message protocol | ✅ | 4-byte big-endian length prefix |
| sub-session (NewSubSession) | ✅ | yamux over yamux |
| server session management | ✅ | 20s heartbeat, automatic reconnect |
| work connection | ✅ | RequestNewWorkConn |
| port scan | ✅ | concurrent TCP scan |
| system status | ✅ | OS/CPU/memory/network interfaces |
| mDNS discovery | ✅ | multicast_dns library |
| mDNS registration | ✅ | HTTP + gateway service |
| multicast UDP | ✅ | RawDatagramSocket |
| IPv6 direct | ✅ | server/client tasks |
| IPv6 address exchange | ✅ | public IPv6 detection |
| Ping/Pong | ✅ | heartbeat keepalive |
| connectivity check | ✅ | TCP/UDP/TLS |
| HTTP admin UI | ✅ | shelf + QR code |
| gRPC admin service | ✅ | port 55443 |
| automatic login | ✅ | API issues a JWT |
| QR code generation | ✅ | terminal ASCII + BMP |
| config file | ✅ | gateway-go.yaml |
| DeleteGatewayJwt | ✅ | delete the token and disconnect |
| CLI commands | ✅ | init/test/config/token |
| library mode | ✅ | can be embedded in other apps |

### Features limited by the platform

| Feature | Status | Description |
|------|------|------|
| SSH terminal | ⚠️ | pure Dart has no PTY support; falls back to TCP forwarding |
| serial connection | ❌ | pure Dart does not support it; FFI is required |
| TAP/TUN virtual NIC | ❌ | pure Dart does not support it; FFI is required |
| P2P/KCP hole punching | ✅ | pure Dart KCP + FEC header compatible, no RS erasure coding |
| Docker container discovery | ❌ | requires a Docker API client |

## Install

### Prerequisites

- Dart SDK >= 3.0.0

### Build from source

```bash
cd gateway_dart
dart pub get
dart compile exe bin/gateway_dart.dart -o gateway_dart
```

### Run directly

```bash
dart run bin/gateway_dart.dart
```

## Usage

### Standalone

```bash
# log in with a token
./gateway_dart -t <your-jwt-token>

# use a config file
./gateway_dart -c /path/to/gateway-go.yaml

# initialize the config file
./gateway_dart init

# print the version
./gateway_dart -v
```

### Use as a library

```dart
import 'package:gateway_dart/gateway_dart.dart';

void main() async {
  // Option 1: log in with a token
  await startWithToken('your-jwt-token');
  run();

  // Option 2: use a config file
  configFilePath = '/path/to/gateway-go.yaml';
  await startWithConfigFile();
  run();
}
```

### Environment variables

| Variable | Description |
|------|------|
| `GatewayConfigFilePath` | config file path |
| `GatewayLoginToken` | JWT login token |
| `SNAP_USER_DATA` | Snap application data directory |

## Config file

The config file format is fully compatible with gateway-go:

```yaml
gatewayuuid: "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
logconfig:
  enablestdout: true
  logfilepath: ""
http_service_port: 34323
loginwithtokenmap:
  <run-id>: <jwt-token>
```

## Service ports

| Service | Port | Description |
|------|------|------|
| HTTP | 34323 | admin UI + QR code |
| gRPC | 55443 | GatewayLoginManager |

## Architecture

```
┌─────────────────────────────────────────────────────────┐
│                     gateway_dart                         │
└─────────────────────────────────────────────────────────┘
                           │
    ┌──────────────────────┼──────────────────────┐
    │                      │                      │
    ▼                      ▼                      ▼
┌─────────────┐   ┌──────────────┐   ┌──────────────────┐
│ OpenIoTHub  │   │ Gateway      │   │ Local Services   │
│ Server(TCP) │◄──│ Manager      │   │ HTTP :34323      │
│ via yamux   │   │ Sessions     │   │ gRPC :55443      │
└─────────────┘   └──────────────┘   └──────────────────┘
       │                  │
       │ Streams          │ HandleStream
       ▼                  ▼
┌─────────────────────────────────────────────────────────┐
│                  HandleStream (dispatch)                  │
├────────┬────────┬────────┬────────┬─────────────────────┤
│ TCP    │ WS/WSS │ SSH    │ Ping   │ NewService          │
│ STCP   │        │        │ Pong   │ mDNS/scan/status... │
│ UDP    │        │        │        │                     │
└────────┴────────┴────────┴────────┴─────────────────────┘
```

## Protocol compatibility

gateway_dart and gateway-go use the same wire protocol:

- **Message format**: msgio (4-byte big-endian length + payload), two frames: `[len][type]` + `[len][json_body]`
- **Multiplexing**: yamux, wire-compatible with `libp2p/go-yamux`
- **Config file**: `gateway-go.yaml`, shared by each implementation

## License

Same as the gateway-go project.
