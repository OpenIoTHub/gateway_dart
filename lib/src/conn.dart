import 'dart:io';
import 'utils.dart';

/// TCP port forwarding
Future<void> joinTCP(dynamic stream, String ip, int port) async {
  final conn = await Socket.connect(ip, port,
      timeout: const Duration(seconds: 30));
  joinStreamAndSocket(stream, conn);
}

/// TLS/STCP port forwarding
Future<void> joinSTCP(dynamic stream, String ip, int port) async {
  final conn = await SecureSocket.connect(ip, port);
  joinStreamAndSocket(stream, conn);
}

/// UDP forwarding
Future<void> joinUDP(dynamic stream, String ip, int port) async {
  final isIPv6 = ip.contains(':');
  final socket = await RawDatagramSocket.bind(
    isIPv6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4,
    0,
  );
  final targetAddr = InternetAddress(ip);

  // stream -> UDP
  () async {
    try {
      while (!stream.isClosed) {
        final data = await stream.readAvailable();
        if (data == null) break;
        socket.send(data, targetAddr, port);
      }
    } catch (_) {}
    socket.close();
  }();

  // UDP -> stream
  socket.listen((event) {
    if (event == RawSocketEvent.read) {
      final dg = socket.receive();
      if (dg != null) {
        try {
          stream.write(dg.data);
        } catch (_) {}
      }
    }
  }, onDone: () => stream.close(), onError: (_) => stream.close());
}

/// WebSocket forwarding
Future<void> joinWs(
    dynamic stream, String url, String protocol, String origin) async {
  final wsUrl = Uri.parse(url);
  final ws = await WebSocket.connect(
    wsUrl.toString(),
    protocols: protocol.isNotEmpty ? [protocol] : null,
  );

  // stream -> ws
  () async {
    try {
      while (!stream.isClosed) {
        final data = await stream.readAvailable();
        if (data == null) break;
        ws.add(data);
      }
    } catch (_) {}
    await ws.close();
  }();

  // ws -> stream
  ws.listen(
    (data) {
      try {
        if (data is List<int>) {
          stream.write(data);
        } else if (data is String) {
          stream.write(data.codeUnits);
        }
      } catch (_) {}
    },
    onDone: () => stream.close(),
    onError: (_) => stream.close(),
  );
}

/// WSS forwarding (same as WS, WebSocket.connect handles TLS for wss:// URLs)
Future<void> joinWss(
    dynamic stream, String url, String protocol, String origin) async {
  return joinWs(stream, url, protocol, origin);
}

/// SSH connection (simplified - pipe TCP since Dart has no built-in SSH)
Future<void> joinSSH(dynamic stream, String ip, int port,
    String userName, String password) async {
  print('SSH: Dart 版暂不支持完整 SSH 终端，使用 TCP 转发至 $ip:$port');
  await joinTCP(stream, ip, port);
}

/// Serial port (not supported in pure Dart without FFI)
Future<void> joinSerialPort(dynamic stream, dynamic config) async {
  print('Serial port: Dart 版暂不支持串口连接');
  await stream.close();
}
