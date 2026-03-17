import 'package:uuid/uuid.dart';
import 'config.dart' as config;
import 'gateway_manager.dart';
import 'autosetup.dart';
import 'models.dart';
import 'utils.dart';

Future<void> startWithToken(String token) async {
  try {
    await gatewayManager.addServer(token);
    print('登录成功！');
  } catch (e) {
    print('登录失败: $e，请重新登录');
  }
}

Future<void> startWithConfigFile() async {
  print('使用的配置文件位置：${config.configFilePath}');

  try {
    final loaded = config.loadConfigFile(config.configFilePath);
    config.configMode = loaded;
  } catch (e) {
    print('读取/解析配置文件失败: $e');
    return;
  }

  if (config.configMode.gatewayUuid.length < 35) {
    config.configMode.gatewayUuid = const Uuid().v4();
    config.writeConfigFile(config.configMode, config.configFilePath);
  }

  // Ensure loginWithTokenMap is initialized (matches Go's nil check + make)
  // ignore: unnecessary_null_comparison
  if (config.configMode.loginWithTokenMap == null) {
    config.configMode.loginWithTokenMap = {};
  }

  config.setupLogging(config.configMode.logConfig);

  if (config.configMode.loginWithTokenMap.isEmpty) {
    try {
      await autoLoginAndDisplayQRCode();
    } catch (e) {
      print('自动登录失败: $e');
    }
  }

  for (final token in config.configMode.loginWithTokenMap.values) {
    try {
      await gatewayManager.addServer(token);
      final tokenModel = decodeUnverifiedToken(token);
      displayQRCodeById(tokenModel.runId, tokenModel.host);
    } catch (e) {
      print('添加服务器失败: $e');
    }
  }
}
