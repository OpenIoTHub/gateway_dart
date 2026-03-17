import 'dart:async';
import 'package:grpc/grpc.dart';
import 'package:protobuf/protobuf.dart';
import 'config.dart' as config;
import 'gateway_manager.dart';
import 'models.dart';
import 'client.dart' show isLibrary;
import 'http_server.dart' show registerGatewayMDNS;

const int grpcPort = 55443;

// --- Protobuf message definitions (hand-coded, matching gateway.proto) ---

class Token extends GeneratedMessage {
  static final BuilderInfo _i = BuilderInfo('Token', package: const PackageName('pb'))
    ..aOS(1, 'Value', protoName: 'Value')
    ..hasRequiredFields = false;

  Token() : super();
  factory Token.fromBuffer(List<int> data) => Token()..mergeFromBuffer(data);
  factory Token.fromJson(String json) => Token()..mergeFromJson(json);

  @override
  BuilderInfo get info_ => _i;
  @override
  Token createEmptyInstance() => Token();
  @override
  Token clone() => Token()..mergeFromMessage(this);

  String get value => $_getSZ(0);
  set value(String v) => $_setString(0, v);

  static Token create() => Token();
}

class LoginResponse extends GeneratedMessage {
  static final BuilderInfo _i = BuilderInfo('LoginResponse', package: const PackageName('pb'))
    ..a<int>(1, 'Code', PbFieldType.O3, protoName: 'Code')
    ..aOS(2, 'Message', protoName: 'Message')
    ..aOB(3, 'LoginStatus', protoName: 'LoginStatus')
    ..hasRequiredFields = false;

  LoginResponse() : super();
  factory LoginResponse.fromBuffer(List<int> data) => LoginResponse()..mergeFromBuffer(data);

  @override
  BuilderInfo get info_ => _i;
  @override
  LoginResponse createEmptyInstance() => LoginResponse();
  @override
  LoginResponse clone() => LoginResponse()..mergeFromMessage(this);

  int get code => $_getIZ(0);
  set code(int v) => $_setSignedInt32(0, v);

  String get message => $_getSZ(1);
  set message(String v) => $_setString(1, v);

  bool get loginStatus => $_getBF(2);
  set loginStatus(bool v) => $_setBool(2, v);

  static LoginResponse create() => LoginResponse();
}

class Empty extends GeneratedMessage {
  static final BuilderInfo _i = BuilderInfo('Empty', package: const PackageName('google.protobuf'))
    ..hasRequiredFields = false;

  Empty() : super();
  factory Empty.fromBuffer(List<int> data) => Empty()..mergeFromBuffer(data);

  @override
  BuilderInfo get info_ => _i;
  @override
  Empty createEmptyInstance() => Empty();
  @override
  Empty clone() => Empty()..mergeFromMessage(this);

  static Empty create() => Empty();
}

// --- gRPC Service ---

class GatewayLoginManagerService extends Service {
  @override
  String get $name => 'pb.GatewayLoginManager';

  GatewayLoginManagerService() {
    $addMethod(ServiceMethod<Empty, LoginResponse>(
      'CheckGatewayLoginStatus',
      checkGatewayLoginStatus,
      false,
      false,
      (List<int> value) => Empty.fromBuffer(value),
      (LoginResponse value) => value.writeToBuffer(),
    ));
    $addMethod(ServiceMethod<Token, LoginResponse>(
      'LoginServerByToken',
      loginServerByToken,
      false,
      false,
      (List<int> value) => Token.fromBuffer(value),
      (LoginResponse value) => value.writeToBuffer(),
    ));
  }

  Future<LoginResponse> checkGatewayLoginStatus(
      ServiceCall call, Empty request) async {
    return LoginResponse()
      ..code = 0
      ..message = '网关登录状态'
      ..loginStatus = gatewayManager.logged;
  }

  Future<LoginResponse> loginServerByToken(
      ServiceCall call, Token request) async {
    if (gatewayManager.logged && !isLibrary) {
      return LoginResponse()
        ..code = 1
        ..message = '网关已经登录服务器'
        ..loginStatus = gatewayManager.logged;
    }

    TokenClaims tokenModel;
    try {
      tokenModel = decodeUnverifiedToken(request.value);
    } catch (e) {
      print('token错误: $e');
      return LoginResponse()
        ..code = 1
        ..message = 'token错误'
        ..loginStatus = gatewayManager.logged;
    }

    try {
      await gatewayManager.addServer(request.value);
    } catch (e) {
      return LoginResponse()
        ..code = 1
        ..message = e.toString()
        ..loginStatus = gatewayManager.logged;
    }

    config.configMode.loginWithTokenMap[tokenModel.runId] = request.value;
    try {
      config.writeConfigFile(config.configMode, config.configFilePath);
    } catch (e) {
      print('保存配置文件失败: $e');
    }

    return LoginResponse()
      ..code = 0
      ..message = '登录成功！'
      ..loginStatus = gatewayManager.logged;
  }
}

/// Start gRPC server on the configured port.
/// Registers mDNS after server starts listening (matches Go's flow).
Future<void> startGRPC() async {
  final server = Server.create(
    services: [GatewayLoginManagerService()],
  );

  try {
    await server.serve(address: config.grpcAddr.isEmpty ? '0.0.0.0' : config.grpcAddr, port: grpcPort);
    print('Grpc 监听端口: $grpcPort');
    registerGatewayMDNS(grpcPort);
  } catch (e) {
    print('gRPC 服务启动失败: $e');
  }
}
