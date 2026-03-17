import 'dart:io';
import 'models.dart';
import 'info.dart' as info;
import 'protocol/yamux.dart';
import 'protocol/msgio.dart';

/// Login to the OpenIoTHub server, returns a yamux session.
Future<YamuxSession> loginServer(String tokenStr) async {
  final token = decodeUnverifiedToken(tokenStr);
  final conn = await Socket.connect(
    token.host,
    token.tcpPort,
    timeout: const Duration(seconds: 2),
  );

  final login = GatewayLogin(
    token: tokenStr,
    os: Platform.operatingSystem,
    arch: _getArch(),
    version: info.version,
  );
  try {
    writeMsgToSocket(conn, 'GatewayLogin', login.toMap());
  } catch (e) {
    conn.destroy();
    rethrow;
  }

  final session = createServerSession(conn);
  print('login OK!');
  return session;
}

/// Create a new work connection to the server.
Future<Socket> loginWorkConn(String tokenStr) async {
  final token = decodeUnverifiedToken(tokenStr);
  final conn = await Socket.connect(token.host, token.tcpPort);

  final loginWork = GatewayWorkConn(
    runId: token.runId,
    secret: tokenStr,
    version: info.version,
  );
  try {
    writeMsgToSocket(conn, 'GatewayWorkConn', loginWork.toMap());
  } catch (e) {
    conn.destroy();
    rethrow;
  }

  return conn;
}

String _getArch() {
  // Dart doesn't expose CPU arch directly; use a best guess
  final is64 = 0x7FFFFFFFFFFFFFFF > 0;
  if (Platform.isMacOS || Platform.isLinux) {
    return is64 ? 'amd64' : '386';
  }
  return is64 ? 'amd64' : '386';
}
