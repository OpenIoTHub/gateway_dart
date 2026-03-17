# gateway-go vs gateway_dart 功能对照

## 目录结构对照

| gateway-go | gateway_dart | 说明 |
|-----------|-------------|------|
| `main.go` | `bin/gateway_dart.dart` | CLI 入口 |
| `cmd/main.go` | - | 库模式入口（Dart 通过 library 导出） |
| `client/lib.go` | `lib/src/client.dart` | 运行入口 |
| `client/http.go` | `lib/src/http_server.dart` | HTTP 服务 |
| `client/grpc.go` | `lib/src/grpc_server.dart` | gRPC 服务 |
| `client/mdns.go` | `lib/src/http_server.dart` | mDNS 注册（集成在 HTTP 中） |
| `services/startup.go` | `lib/src/startup.dart` | 启动逻辑 |
| `services/serverSession.go` | `lib/src/server_session.dart` | 服务器会话 |
| `services/gatewayManager.go` | `lib/src/gateway_manager.dart` | 网关管理器 |
| `services/http_handler.go` | `lib/src/http_server.dart` | HTTP 处理器 |
| `services/autosetup.go` | `lib/src/autosetup.dart` | 自动登录 |
| `netservice/handle/handle.go` | `lib/src/handle.dart` | 流处理/分发 |
| `netservice/services/login/login.go` | `lib/src/login.dart` | 登录逻辑 |
| `netservice/services/connect/conn/tcp.go` | `lib/src/conn.dart` | TCP/STCP |
| `netservice/services/connect/conn/udp.go` | `lib/src/conn.dart` | UDP |
| `netservice/services/connect/conn/ws.go` | `lib/src/conn.dart` | WS/WSS |
| `netservice/services/connect/conn/ssh.go` | `lib/src/conn.dart` | SSH（降级） |
| `netservice/services/connect/conn/serialPort.go` | `lib/src/conn.dart` | 串口（不支持） |
| `netservice/services/connect/service/serviceHdl.go` | `lib/src/service_handlers.dart` | 服务分发 |
| `netservice/services/connect/service/scanPort.go` | `lib/src/service_handlers.dart` | 端口扫描 |
| `netservice/services/connect/service/check.go` | `lib/src/service_handlers.dart` | 连通性检测 |
| `netservice/services/connect/service/getIPv6Addr.go` | `lib/src/service_handlers.dart` | IPv6 地址 |
| `netservice/services/connect/service/listenMulticastUDP.go` | `lib/src/service_handlers.dart` | 组播 UDP |
| `netservice/services/connect/tapTun/` | - | TAP/TUN（不支持） |
| `netservice/services/connect/service/mdns/` | `lib/src/service_handlers.dart` | mDNS 发现 |
| `tasks/tasks.go` | `lib/src/tasks.dart` | 任务调度 |
| `tasks/ipv6ClientServer.go` | `lib/src/tasks.dart` | IPv6 直连 |
| `models/models.go` | `lib/src/models.dart` | 数据模型 |
| `models/chansData.go` | `lib/src/models.dart` | 通道数据 |
| `config/config.go` | `lib/src/config.dart` | 配置变量 |
| `config/config_file.go` | `lib/src/config.dart` | 配置文件 |
| `config/logging.go` | `lib/src/config.dart` | 日志配置 |
| `chans/chans.go` | `lib/src/utils.dart` | 全局通道 |
| `info/info.go` | `lib/src/info.dart` | 版本信息 |
| `utils/qr/` | `lib/src/utils.dart` | 二维码 |
| `register/` | `lib/src/utils.dart` | mDNS 注册 |
| - | `lib/src/protocol/yamux.dart` | yamux 协议 |
| - | `lib/src/protocol/msgio.dart` | msgio 协议 |
| - | `lib/gateway_dart.dart` | 库导出 |

## 依赖对照

| gateway-go 依赖 | gateway_dart 依赖 |
|----------------|------------------|
| `urfave/cli/v2` | `args` |
| `gin-gonic/gin` | `shelf` + `shelf_router` |
| `google.golang.org/grpc` | `grpc` |
| `libp2p/go-yamux` | 自实现 `protocol/yamux.dart` |
| `grandcat/zeroconf` | `multicast_dns` |
| `skip2/go-qrcode` | `qr` |
| `OpenIoTHub/utils/v2` | 自实现 `protocol/msgio.dart` + `models.dart` |
| `shirou/gopsutil/v3` | `dart:io` ProcessInfo |
| `golang.org/x/crypto/ssh` | - (TCP 转发降级) |
| `golang.org/x/net/websocket` | `dart:io` WebSocket |
| `gopkg.in/yaml.v3` | `yaml` |
| `moby/moby/client` | - (未实现) |
| `OpenIoTHub/water` | - (未实现) |
| `jacobsa/go-serial` | - (未实现) |

## 协议兼容性

两者使用完全相同的线协议，可以互操作：

- msgio 帧格式：`[4字节大端长度][载荷]`
- 消息格式：`[len][type_string]` + `[len][json_body]`
- yamux 帧格式：12 字节头 + 可选载荷
- 配置文件：`gateway-go.yaml` 完全兼容
