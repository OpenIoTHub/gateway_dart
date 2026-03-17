# gateway_dart 未实现/受限功能

本文档列出 gateway_dart 相对于 gateway-go 参考实现的差异和限制。

## 受平台限制的功能

### 1. SSH 终端（降级为 TCP 转发）

- **Go 版**: 完整 SSH 客户端（`golang.org/x/crypto/ssh`），含 PTY 分配和 Shell 会话
- **Dart 版**: 纯 Dart 无内置 SSH 客户端，降级为 TCP 端口转发
- **影响**: SSH 连接仍然可用（通过 TCP 转发到 SSH 端口），但无法提供完整的交互式终端
- **解决方案**: 可通过 FFI 绑定 libssh2 或 dartssh2 包实现

### 2. 串口连接

- **Go 版**: 通过 `go-serial` 包支持串口连接
- **Dart 版**: 纯 Dart 不支持串口操作
- **影响**: `ConnectSerialPort` 消息会返回不支持提示
- **解决方案**: 可通过 FFI 绑定平台串口 API 实现

### 3. TAP/TUN 虚拟网卡

- **Go 版**: 通过 `water` 库支持 TAP/TUN，含 IP 动态配置
- **Dart 版**: 纯 Dart 不支持虚拟网卡操作
- **影响**: `tap`/`tun` 类型的 NewService 消息会返回不支持提示
- **解决方案**: 可通过 FFI 绑定平台 TUN/TAP API 实现

### 4. P2P/KCP 打洞

- **Go 版**: 通过 `github.com/OpenIoTHub/utils/v2/net/p2p/gateway` 实现 KCP 打洞（FEC 10/3）
- **Dart 版**: 已实现纯 Dart KCP 协议栈 + FEC 头编解码，Server/Client 流程与 Go 版对齐
- **限制**: FEC 仅做头部编解码（发送 data shard、跳过 parity shard），未实现 Reed-Solomon 纠删恢复，丢包时依赖 KCP 自身重传
- **影响**: P2P 直连可用；高丢包率场景下性能略低于 Go 版

### 5. Docker 容器发现

- **Go 版**: 通过 Docker API 发现运行中的容器及其端口，合并到 mDNS 服务列表
- **Dart 版**: 未实现
- **影响**: 无法自动发现 Docker 容器服务
- **解决方案**: 可通过 HTTP 调用 Docker Unix Socket API 实现

## 功能差异

### 6. mDNS 发布

- **Go 版**: 使用 `zeroconf.Register` 向局域网完整发布 mDNS 记录
- **Dart 版**: 使用 `multicast_dns` 包，主要支持查询；发布能力有限
- **影响**: 局域网中其他设备可能无法通过 mDNS 发现 Dart 网关
- **解决方案**: 使用 FFI 绑定 Avahi/Bonjour 或自行实现 mDNS 响应

### 7. gRPC Reflection

- **Go 版**: gRPC 服务注册了 Reflection，支持 grpcurl 等工具动态发现
- **Dart 版**: gRPC 服务已实现但未注册 Reflection
- **影响**: 无法使用 grpcurl 等工具动态发现服务方法

### 8. 系统状态信息

- **Go 版**: 使用 `gopsutil` 获取详细的 CPU/内存/磁盘/IO 信息
- **Dart 版**: 使用 `ProcessInfo` 获取基础内存信息，CPU/磁盘/IO 为估算值
- **影响**: 系统状态信息精度低于 Go 版

### 9. 构建时版本注入

- **Go 版**: 通过 `-ldflags` 在编译时注入 version/commit/date
- **Dart 版**: version/commit/date 为固定值
- **解决方案**: 可通过构建脚本生成 Dart 常量文件

## 与 gateway-go 完全对齐的功能

以下功能已完整实现，与 gateway-go 行为一致：

- ✅ TCP/STCP/UDP/WebSocket/WSS 转发
- ✅ yamux 多路复用协议（含嵌套子会话）
- ✅ msgio 消息编解码
- ✅ JWT Token 解析与登录
- ✅ 服务器会话管理（20s 心跳、异步互斥锁、自动重连）
- ✅ 工作连接（RequestNewWorkConn，直接在原始 TCP 上处理）
- ✅ 子会话（NewSubSession，yamux over yamux）
- ✅ 网关管理器（多服务器支持）
- ✅ HTTP 管理界面 + PNG 二维码
- ✅ gRPC 管理服务（CheckGatewayLoginStatus, LoginServerByToken）
- ✅ mDNS 服务发现与注册
- ✅ 端口扫描（含错误响应）
- ✅ 组播 UDP 监听
- ✅ IPv6 直连（协议顺序与 Go 版一致：先读 msg 再建 yamux）
- ✅ IPv6 公网地址检测与交换
- ✅ Ping/Pong
- ✅ P2P/KCP 打洞（Server/Client，FEC 头兼容）
- ✅ 连通性检测（TCP/UDP/TLS）
- ✅ DeleteGatewayJwt（删除 token、断开会话、写回配置）
- ✅ 自动登录（优先 gRPC API，降级 HTTP API）
- ✅ 配置文件读写（gateway-go.yaml，含 SNAP_USER_DATA 环境支持）
- ✅ CLI 命令（init/test/config/token/version）
- ✅ 库模式集成
- ✅ 环境变量支持（GatewayConfigFilePath、GatewayLoginToken、SNAP_USER_DATA）
- ✅ 统一日志系统
