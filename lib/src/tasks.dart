import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'config.dart' as config;
import 'utils.dart';
import 'handle.dart' as handle;
import 'protocol/yamux.dart';
import 'protocol/msgio.dart';
import 'models.dart';

void runTasks() {
  _ipv6ServerTask();
  _ipv6ClientTask();
}

/// JWT 片段数为 3（与 [decodeUnverifiedToken] 一致）。
bool _looksLikeJwt(String s) {
  final t = s.trim();
  return t.isNotEmpty && t.split('.').length == 3;
}

/// 多账号时优先用 [runId] 查配置；否则仅有一个已登录 token 时作为回退。
String _tokenForRunId(String runId) {
  final map = config.configMode.loginWithTokenMap;
  if (runId.isNotEmpty) {
    final v = map[runId];
    if (v != null && v.isNotEmpty) return v;
  }
  if (map.length == 1) {
    final only = map.values.first;
    if (only.isNotEmpty) return only;
  }
  return '';
}

/// IPv6 对端首条消息里可能带 JWT（Result）或带 RunId 的 JSON，用于与主会话一致地传递 token。
String _tokenFromIpv6Preamble(Object? rawMsg) {
  if (rawMsg is! JsonResponse) return '';
  final r = rawMsg.result.trim();
  if (_looksLikeJwt(r)) return r;
  if (r.isEmpty) return '';
  try {
    final m = json.decode(r) as Map<String, dynamic>;
    final rid = m['RunId']?.toString() ?? '';
    return _tokenForRunId(rid);
  } catch (_) {
    return '';
  }
}

/// Listen on IPv6 for direct P2P connections.
void _ipv6ServerTask() {
  ServerSocket.bind(InternetAddress.anyIPv6, 0).then((server) {
    config.ipv6ListenTcpHandlePort = server.port;
    print('ipv6 server listening on ${server.port}');

    server.listen((conn) {
      print('ipv6 server handle conn ${conn.remoteAddress.address}:${conn.remotePort}');
      _ipv6ClientHandle(conn);
    });
  }).catchError((e) {
    print('ipv6 server error: $e');
  });
}

/// Handle incoming IPv6 connection.
/// Protocol matches Go: read one msgio message on raw TCP first (token check),
/// then create yamux session on the same connection.
Future<void> _ipv6ClientHandle(Socket conn) async {
  try {
    final wrapper = RawSocketStream(conn);
    String tokenStr = '';
    try {
      final (_, rawMsg) = await readMsg(wrapper);
      tokenStr = _tokenFromIpv6Preamble(rawMsg);
    } catch (e) {
      print('ipv6 server 首条消息读取失败: $e');
      conn.destroy();
      return;
    }
    if (tokenStr.isEmpty) {
      tokenStr = _tokenForRunId('');
    }
    if (tokenStr.isEmpty) {
      print('ipv6 server: 无法解析网关 token，P2P 等能力将不可用');
    }
    final session = wrapper.toYamuxSession(isServer: true);
    print('ipv6 server handle session ${conn.remoteAddress.address}');
    unawaited(handle.handleSession(session, tokenStr).catchError((e) {
      print('ipv6 server session error: $e');
    }));
  } catch (e) {
    print('从stream读取数据错误: $e');
    conn.destroy();
  }
}

/// Pick up IPv6 client tasks from the channel and connect to the remote.
void _ipv6ClientTask() {
  () async {
    while (true) {
      try {
        final task = await clientTaskChan.receive();
        print('====获取到任务');
        final ip = task.ipv6AddrIp;
        final port = task.ipv6AddrPort;

        final conn = await Socket.connect(ip, port);
        print('ipv6 net.DialTCP connected: $ip');

        try {
          final preamble = task.runId.isNotEmpty
              ? json.encode({'RunId': task.runId})
              : '';
          writeMsgToSocket(
              conn,
              'JsonResponse',
              JsonResponse(code: 0, msg: '', result: preamble).toMap());
        } catch (e) {
          print('ipv6 msg.WriteMsg: $e');
          conn.destroy();
          continue;
        }

        final session = createServerSession(conn);
        final tokenStr = _tokenForRunId(task.runId);
        if (tokenStr.isEmpty) {
          print(
              'ipv6 p2p client: 无法根据 RunId "${task.runId}" 解析 token，P2P 等能力将不可用');
        }
        print('ipv6 p2p client HandleSession');
        unawaited(handle.handleSession(session, tokenStr).catchError((e) {
          print('ipv6 p2p client session error: $e');
        }));
      } catch (e) {
        print('ipv6 client task error: $e');
      }
    }
  }();
}
