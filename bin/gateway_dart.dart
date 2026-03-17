import 'dart:io';
import 'package:args/args.dart';
import 'package:gateway_dart/gateway_dart.dart';

void main(List<String> arguments) async {
  isLibrary = false;
  initFromEnvironment();

  final parser = ArgParser()
    ..addCommand('init',
        ArgParser()..addOption('config', abbr: 'c', defaultsTo: configFilePath))
    ..addCommand('test')
    ..addOption('config',
        abbr: 'c', defaultsTo: configFilePath, help: 'config file path')
    ..addOption('token',
        abbr: 't', defaultsTo: '', help: 'login server by gateway token')
    ..addFlag('version', abbr: 'v', negatable: false, help: 'show version')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'show help');

  try {
    final results = parser.parse(arguments);

    if (results['help'] as bool) {
      _printUsage(parser);
      exit(0);
    }

    if (results['version'] as bool) {
      print(buildVersion(version, '', '', ''));
      exit(0);
    }

    if (results.command?.name == 'init') {
      final initResults = results.command!;
      configFilePath = initResults['config'] as String;
      initConfigFile();
      exit(0);
    }

    if (results.command?.name == 'test') {
      print('ok');
      exit(0);
    }

    // Main action
    configFilePath = results['config'] as String;
    final token = results['token'] as String;

    // Check environment variables
    final envConfig = Platform.environment['GatewayConfigFilePath'];
    if (envConfig != null && envConfig.isNotEmpty) {
      configFilePath = envConfig;
    }
    final envToken = Platform.environment['GatewayLoginToken'];

    printLogo();

    final effectiveToken = token.isNotEmpty ? token : (envToken ?? '');
    if (effectiveToken.isNotEmpty) {
      await startWithToken(effectiveToken);
    } else {
      if (!File(configFilePath).existsSync()) {
        initConfigFile();
      }
      await startWithConfigFile();
    }

    run();

    // Keep the process alive
    await _keepAlive();
  } on FormatException catch (e) {
    print('Error: ${e.message}');
    _printUsage(parser);
    exit(1);
  }
}

void _printUsage(ArgParser parser) {
  print('Usage: gateway_dart [options] [command]');
  print('');
  print('OpenIoTHub Gateway - Dart implementation');
  print('');
  print('Commands:');
  print('  init    Initialize config file');
  print('  test    Test command');
  print('');
  print('Options:');
  print(parser.usage);
}

Future<void> _keepAlive() async {
  // Keep the process alive indefinitely
  await Future.delayed(const Duration(days: 365 * 100));
}
