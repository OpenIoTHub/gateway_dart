import 'dart:async';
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
    try {
      await readMsg(wrapper);
    } catch (e) {
      print('ipv6 server 首条消息读取失败: $e');
      conn.destroy();
      return;
    }
    final session = wrapper.toYamuxSession(isServer: true);
    print('ipv6 server handle session ${conn.remoteAddress.address}');
    unawaited(handle.handleSession(session, '').catchError((e) {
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
          writeMsgToSocket(conn, 'JsonResponse',
              JsonResponse(code: 0, msg: '', result: '').toMap());
        } catch (e) {
          print('ipv6 msg.WriteMsg: $e');
          conn.destroy();
          continue;
        }

        final session = createServerSession(conn);
        print('ipv6 p2p client HandleSession');
        unawaited(handle.handleSession(session, '').catchError((e) {
          print('ipv6 p2p client session error: $e');
        }));
      } catch (e) {
        print('ipv6 client task error: $e');
      }
    }
  }();
}
