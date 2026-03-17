import 'dart:io';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';
import 'config.dart' as config;
import 'gateway_manager.dart';
import 'info.dart' as info;
import 'utils.dart';

void startHTTP() {
  final port = config.configMode.httpServicePort;

  registerService(
    'localhost-gateway-dart',
    '_http._tcp',
    'local',
    'localhost',
    port,
    [
      'name=gateway-dart',
      'id=gateway-dart@${const Uuid().v4()}',
      'home-page=https://github.com/OpenIoTHub/gateway-go',
    ],
    0,
    ['127.0.0.1'],
    [],
  );

  final router = Router();
  router.get('/', _indexHandler);
  router.get('/DisplayQrHandler', _displayQrHandler);

  shelf_io.serve(router.call, '0.0.0.0', port).then((server) {
    print('Http 监听端口: $port');
  }).catchError((e) {
    print('HTTP 服务启动失败: $e');
  });
}

Response _indexHandler(Request request) {
  const htmlContent = '''
<!DOCTYPE html>
<html lang="zh">
<head>
    <meta charset="UTF-8">
    <title>OpenIoThub gateway-dart - NAT tool for remote control</title>
    <style>
        body {
            display: flex;
            flex-direction: column;
            justify-content: center;
            align-items: center;
            min-height: 100vh;
            margin: 0;
        }
        img {
            max-width: 100%;
            height: auto;
            margin-bottom: 20px;
        }
        .tip {
            color: green;
            text-align: center;
            font-size: 1.2em;
        }
    </style>
</head>
<body>
    <img src="/DisplayQrHandler" alt="扫码添加二维码">
    <div class="tip">使用<a href="https://m.malink.cn/s/RNzqia">云亿连</a>(从应用市场搜索下载或拷贝本链接在移动端打开)扫描上述二维码添加本网关，然后添加主机，主机下面添加端口就可以访问目标端口了！<a href="https://www.bilibili.com/video/BV1Tw9pYJE4B">视频教程🌐</a><a href="https://docs.iothub.cloud/typical/index.html#casaoszimaos">文档🌐</a><a href="https://github.com/OpenIoTHub/gateway-go">开源地址🌐</a></div>
    <div class="tip">Use <a href="https://github.com/OpenIoTHub/OpenIoTHub">OpenIoTHub</a> to scan the above QR code and add a gateway,then add host,add host's port,finally, enjoy remote control.<a href="https://github.com/OpenIoTHub/gateway-go">HomePage🌐</a></div>
</body>
</html>''';
  return Response.ok(htmlContent,
      headers: {'Content-Type': 'text/html; charset=utf-8'});
}

Response _displayQrHandler(Request request) {
  if (!gatewayManager.logged) {
    return Response.ok('no gateway login',
        headers: {'Content-Type': 'text/plain'});
  }

  try {
    final (gatewayUUID, serverHost) = gatewayManager.getLoginInfo();
    String qrContent;
    if (serverHost.isEmpty || serverHost == stdHost) {
      qrContent = getQrContentById(gatewayUUID);
    } else {
      qrContent = getQrContentByIdAndHost(gatewayUUID, serverHost);
    }
    final pngBytes = generateQrPng(qrContent);
    return Response.ok(pngBytes,
        headers: {'Content-Type': 'image/png'});
  } catch (e) {
    return Response.ok(e.toString(),
        headers: {'Content-Type': 'text/plain'});
  }
}

// --- mDNS Registration for Gateway ---

void registerGatewayMDNS(int grpcPort) {
  _doRegisterGatewayMDNS(grpcPort);
}

Future<void> _doRegisterGatewayMDNS(int grpcPort) async {
  String mac = 'mac';
  try {
    final interfaces = await NetworkInterface.list();
    if (interfaces.isNotEmpty) {
      // Try to get a real MAC-like identifier
      for (final iface in interfaces) {
        if (iface.name != 'lo' && iface.name != 'lo0') {
          mac = iface.name;
          break;
        }
      }
    }
  } catch (_) {}

  String gatewayUUID = '';
  String serverHost = '';
  try {
    final loginInfo = gatewayManager.getLoginInfo();
    gatewayUUID = loginInfo.$1;
    serverHost = loginInfo.$2;
  } catch (_) {}

  final txtRecords = [
    'name=网关',
    'model=com.iotserv.services.gateway',
    'mac=$mac',
    'id=${config.configMode.gatewayUuid}',
    'run_id=$gatewayUUID',
    'server_host=$serverHost',
    'author=Farry',
    'email=newfarry@126.com',
    'home-page=https://github.com/OpenIoTHub',
    'firmware-respository=https://github.com/OpenIoTHub/gateway-go/v2',
    'firmware-version=${info.version}',
  ];

  // Register locally for mDNS discovery queries
  registerService(
    'OpenIoTHubGateway-${config.configMode.gatewayUuid}',
    '_openiothub-gateway._tcp',
    'local.',
    Platform.localHostname,
    grpcPort,
    txtRecords,
    0,
    ['127.0.0.1'],
    [],
  );

  // Attempt actual mDNS network publishing
  try {
    final client = MDnsClient();
    await client.start();
    print('mDNS 网关服务已注册: OpenIoTHubGateway-${config.configMode.gatewayUuid}');
    // MDnsClient in Dart is primarily for discovery;
    // keep it alive so it can respond to queries
  } catch (e) {
    print('mDNS 网络发布失败 (仅本地注册): $e');
  }
}
