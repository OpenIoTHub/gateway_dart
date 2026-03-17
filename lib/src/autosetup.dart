import 'dart:convert';
import 'dart:io';
import 'package:grpc/grpc.dart';
import 'package:protobuf/protobuf.dart';
import 'config.dart' as config;
import 'gateway_manager.dart';
import 'utils.dart';

const String _iotManagerGrpcHost = 'api.iot-manager.iothub.cloud';
const int _iotManagerGrpcPort = 50051;
const String _iotManagerHttpUrl =
    'https://api.iot-manager.iothub.cloud/v1/generateJwtQRCodePair';

// --- Protobuf messages for PublicApi ---

class _Empty extends GeneratedMessage {
  static final BuilderInfo _i =
      BuilderInfo('Empty', package: const PackageName('google.protobuf'))
        ..hasRequiredFields = false;
  _Empty() : super();
  @override
  BuilderInfo get info_ => _i;
  @override
  _Empty createEmptyInstance() => _Empty();
  @override
  _Empty clone() => _Empty()..mergeFromMessage(this);
}

class _JwtQRCodePairResponse extends GeneratedMessage {
  static final BuilderInfo _i = BuilderInfo('JwtQRCodePairResponse',
      package: const PackageName('pb'))
    ..aOS(1, 'GatewayJwt', protoName: 'GatewayJwt')
    ..aOS(2, 'QRCodeForMobileAdd', protoName: 'QRCodeForMobileAdd')
    ..hasRequiredFields = false;
  _JwtQRCodePairResponse() : super();
  factory _JwtQRCodePairResponse.fromBuffer(List<int> data) =>
      _JwtQRCodePairResponse()..mergeFromBuffer(data);
  @override
  BuilderInfo get info_ => _i;
  @override
  _JwtQRCodePairResponse createEmptyInstance() => _JwtQRCodePairResponse();
  @override
  _JwtQRCodePairResponse clone() =>
      _JwtQRCodePairResponse()..mergeFromMessage(this);

  String get gatewayJwt => $_getSZ(0);
  String get qrCodeForMobileAdd => $_getSZ(1);
}

/// gRPC client stub for PublicApi service.
class _PublicApiClient extends Client {
  static final _$generateJwtQRCodePair =
      ClientMethod<_Empty, _JwtQRCodePairResponse>(
    '/pb.PublicApi/GenerateJwtQRCodePair',
    (_Empty value) => value.writeToBuffer(),
    (List<int> value) => _JwtQRCodePairResponse.fromBuffer(value),
  );

  _PublicApiClient(ClientChannel channel) : super(channel);

  ResponseFuture<_JwtQRCodePairResponse> generateJwtQRCodePair(_Empty request,
      {CallOptions? options}) {
    return $createUnaryCall(_$generateJwtQRCodePair, request, options: options);
  }
}

/// Auto-login via gRPC API (matching gateway-go behavior).
/// Falls back to HTTP API if gRPC fails.
Future<void> autoLoginAndDisplayQRCode() async {
  try {
    await _autoLoginViaGrpc();
  } catch (e) {
    print('gRPC 自动登录失败，尝试 HTTP: $e');
    await _autoLoginViaHttp();
  }
}

Future<void> _autoLoginViaGrpc() async {
  final channel = ClientChannel(
    _iotManagerGrpcHost,
    port: _iotManagerGrpcPort,
    options: const ChannelOptions(
      credentials: ChannelCredentials.secure(),
    ),
  );
  try {
    final stub = _PublicApiClient(channel);
    final response = await stub.generateJwtQRCodePair(_Empty());
    await _processAutoLoginResponse(
        response.gatewayJwt, response.qrCodeForMobileAdd);
  } finally {
    await channel.shutdown();
  }
}

Future<void> _autoLoginViaHttp() async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(Uri.parse(_iotManagerHttpUrl));
    request.headers.set('Content-Type', 'application/json');
    request.headers.set('Accept', 'application/json');
    request.write('{}');
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    final result = json.decode(body) as Map<String, dynamic>;

    final gatewayJwt = result['GatewayJwt'] as String? ?? '';
    final qrCodeUrl = result['QRCodeForMobileAdd'] as String? ?? '';

    await _processAutoLoginResponse(gatewayJwt, qrCodeUrl);
  } finally {
    client.close();
  }
}

Future<void> _processAutoLoginResponse(
    String gatewayJwt, String qrCodeUrl) async {
  if (gatewayJwt.isEmpty) {
    throw Exception('GatewayJwt is empty in response');
  }

  await gatewayManager.addServer(gatewayJwt);

  if (qrCodeUrl.isNotEmpty) {
    final uri = Uri.parse(qrCodeUrl);
    final host = uri.queryParameters['host'] ?? '';
    final runId = uri.queryParameters['id'] ?? '';
    if (runId.isEmpty) {
      throw Exception('url id is empty in QRCodeForMobileAdd');
    }
    config.configMode.loginWithTokenMap[runId] = gatewayJwt;
    config.writeConfigFile(config.configMode, config.configFilePath);
    displayQRCodeById(runId, host);
  }
}
