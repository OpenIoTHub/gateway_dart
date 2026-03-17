import 'dart:io';
import 'package:yaml/yaml.dart';
import 'package:uuid/uuid.dart';
import 'models.dart';

const String configFileName = 'gateway-go.yaml';

String configFilePath = './$configFileName';
String gatewayLoginToken = '';
const String grpcAddr = '';
int ipv6ListenTcpHandlePort = 0;

GatewayConfig configMode = GatewayConfig(
  gatewayUuid: const Uuid().v4(),
  logConfig: LogConfig(enableStdout: true, logFilePath: ''),
  httpServicePort: 34323,
);

void initFromEnvironment() {
  final snapUserData = Platform.environment['SNAP_USER_DATA'];
  if (snapUserData != null && snapUserData.isNotEmpty) {
    configFilePath = '$snapUserData/$configFileName';
  }
}

// --- Config File Operations ---

void writeConfigFile(GatewayConfig cfg, String path) {
  final map = cfg.toMap();
  final yamlStr = _toYamlString(map);
  File(path).writeAsStringSync(yamlStr);
}

void initConfigFile() {
  final dir = File(configFilePath).parent.path;
  if (dir != '.' && dir.isNotEmpty) {
    Directory(dir).createSync(recursive: true);
  }
  try {
    writeConfigFile(configMode, configFilePath);
    print('config created');
  } catch (e) {
    print('写入配置文件模板出错，请检查本程序是否具有写入权限！或者手动创建配置文件。');
    print(e);
  }
}

GatewayConfig loadConfigFile(String path) {
  final content = File(path).readAsStringSync();
  final yaml = loadYaml(content);
  if (yaml is YamlMap) {
    return GatewayConfig.fromMap(_yamlToMap(yaml));
  }
  return GatewayConfig();
}

// --- Logging ---

IOSink? _logFile;
bool _loggingInitialized = false;

void setupLogging(LogConfig? logConfig) {
  if (logConfig == null) return;
  _loggingInitialized = true;
  if (logConfig.logFilePath.isNotEmpty) {
    try {
      _logFile = File(logConfig.logFilePath)
          .openWrite(mode: FileMode.append);
    } catch (e) {
      stderr.writeln('打开日志文件失败: $e');
    }
  }
}

/// Unified logging function. All modules should use this instead of print().
/// When logging is not yet initialized, falls back to stdout.
void log(String message) {
  final line = '${DateTime.now().toIso8601String()} $message';
  if (!_loggingInitialized || (configMode.logConfig?.enableStdout ?? true)) {
    // ignore: avoid_print
    print(line);
  }
  _logFile?.writeln(line);
}

// --- YAML Helpers ---

String _toYamlString(Map<String, dynamic> map, [int indent = 0]) {
  final buf = StringBuffer();
  final prefix = '  ' * indent;
  for (final entry in map.entries) {
    if (entry.value == null) {
      buf.writeln('$prefix${entry.key}:');
    } else if (entry.value is Map) {
      if ((entry.value as Map).isEmpty) {
        buf.writeln('$prefix${entry.key}: {}');
      } else {
        buf.writeln('$prefix${entry.key}:');
        buf.write(
            _toYamlString(Map<String, dynamic>.from(entry.value), indent + 1));
      }
    } else if (entry.value is String) {
      buf.writeln('$prefix${entry.key}: "${entry.value}"');
    } else if (entry.value is bool) {
      buf.writeln('$prefix${entry.key}: ${entry.value}');
    } else {
      buf.writeln('$prefix${entry.key}: ${entry.value}');
    }
  }
  return buf.toString();
}

Map<String, dynamic> _yamlToMap(YamlMap yamlMap) {
  final map = <String, dynamic>{};
  for (final entry in yamlMap.entries) {
    final key = entry.key.toString();
    if (entry.value is YamlMap) {
      map[key] = _yamlToMap(entry.value as YamlMap);
    } else if (entry.value is YamlList) {
      map[key] = (entry.value as YamlList).toList();
    } else {
      map[key] = entry.value;
    }
  }
  return map;
}
