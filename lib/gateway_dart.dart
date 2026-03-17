/// OpenIoTHub Gateway - Dart implementation.
///
/// This library provides a NAT traversal gateway compatible with gateway-go.
/// It can be used as a standalone program or embedded as a library.
///
/// ## Quick Start (as library)
///
/// ```dart
/// import 'package:gateway_dart/gateway_dart.dart';
///
/// void main() async {
///   // Option 1: Login with token
///   await startWithToken('your-jwt-token');
///   run();
///
///   // Option 2: Login with config file
///   configFilePath = '/path/to/gateway-go.yaml';
///   await startWithConfigFile();
///   run();
/// }
/// ```
///
/// ## Architecture
///
/// The gateway connects to OpenIoTHub servers via TCP using yamux multiplexing.
/// It accepts remote access requests and forwards traffic to local services
/// (TCP, UDP, WebSocket, SSH, etc.). It also provides HTTP and gRPC management
/// interfaces.
library gateway_dart;

// Core client entry point
export 'src/client.dart' show run, isLibrary;

// Gateway manager for multi-server session management
export 'src/gateway_manager.dart' show gatewayManager, GatewayCtl;

// Startup helpers
export 'src/startup.dart' show startWithToken, startWithConfigFile;

// Configuration
export 'src/config.dart'
    show
        configMode,
        configFilePath,
        gatewayLoginToken,
        writeConfigFile,
        initConfigFile,
        loadConfigFile,
        setupLogging,
        initFromEnvironment,
        log;

// Models
export 'src/models.dart'
    show
        GatewayConfig,
        LogConfig,
        TokenClaims,
        decodeUnverifiedToken,
        Ipv6ClientHandleTask;

// Version info
export 'src/info.dart' show version, buildVersion, printLogo;

// gRPC service (for custom server configurations)
export 'src/grpc_server.dart' show startGRPC, grpcPort;

// HTTP service
export 'src/http_server.dart' show startHTTP;
