import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'protocol/kcp.dart';
import 'protocol/msgio.dart';
import 'handle.dart';

const String _holePunchPacket = 'packFromPeer';
const String _getIpPortPacket = 'getIpPort';
const int _holePunchRepeat = 5;

/// Query the cloud server's UDP API to discover our external (public) IP and port.
/// Sends a raw UDP "getIpPort" packet; the server echoes back "ip:port".
Future<(String, int)> _getExternalAddr(
  RawDatagramSocket socket,
  TokenClaims token,
) async {
  final addrs = await InternetAddress.lookup(token.host);
  if (addrs.isEmpty) {
    throw StateError('DNS resolved no addresses for "${token.host}"');
  }
  final apiAddr = addrs.first;

  socket.send(
    Uint8List.fromList(_getIpPortPacket.codeUnits),
    apiAddr,
    token.udpApiPort,
  );

  final completer = Completer<Datagram>();
  Timer? timer;
  timer = Timer(const Duration(seconds: 3), () {
    if (!completer.isCompleted) {
      completer.completeError(TimeoutException('UDP API response timed out'));
    }
  });

  late StreamSubscription<RawSocketEvent> sub;
  sub = socket.listen((event) {
    if (event == RawSocketEvent.read) {
      final dg = socket.receive();
      if (dg != null && !completer.isCompleted) {
        timer?.cancel();
        sub.cancel();
        completer.complete(dg);
      }
    }
  });

  final datagram = await completer.future;
  sub.cancel();

  final ipPortStr = String.fromCharCodes(datagram.data);
  final lastColon = ipPortStr.lastIndexOf(':');
  if (lastColon == -1) {
    throw FormatException('invalid external addr format: "$ipPortStr"');
  }
  final ip = ipPortStr.substring(0, lastColon);
  final port = int.parse(ipPortStr.substring(lastColon + 1));
  print('discovered external UDP address: $ip:$port');
  return (ip, port);
}

/// Send UDP hole-punch packets to the peer's external and intranet addresses.
Future<void> _sendHolePunch(
  RawDatagramSocket socket,
  String externalIp,
  int externalPort,
  String intranetIp,
  int intranetPort,
) async {
  final targets = <(InternetAddress, int)>[];

  for (final (ip, port) in [(externalIp, externalPort), (intranetIp, intranetPort)]) {
    if (ip.isEmpty || port == 0) continue;
    try {
      targets.add((InternetAddress(ip), port));
    } catch (_) {}
  }

  final payload = Uint8List.fromList(_holePunchPacket.codeUnits);
  for (final (addr, port) in targets) {
    print('sending hole-punch packets to $addr:$port');
    for (int i = 0; i < _holePunchRepeat; i++) {
      socket.send(payload, addr, port);
      await Future.delayed(const Duration(milliseconds: 10));
    }
  }
  await Future.delayed(const Duration(milliseconds: 200));
}

/// KCP handshake (server side): read Ping, reply Pong.
Future<void> _kcpHandshakeServer(KcpStream kcpStream) async {
  final (typeStr, msg) = await readMsg(kcpStream)
      .timeout(const Duration(seconds: 5));
  if (msg is! Ping) {
    throw StateError('P2P KCP handshake: expected Ping, got $typeStr');
  }
  print('P2P KCP handshake: received Ping');
  writeMsg(kcpStream, 'Pong', Pong().toMap());
}

/// KCP handshake (client side): send Ping, expect Pong.
Future<void> _kcpHandshakeClient(KcpStream kcpStream) async {
  writeMsg(kcpStream, 'Ping', {});

  final (typeStr, msg) = await readMsg(kcpStream)
      .timeout(const Duration(seconds: 5));
  if (msg is! Pong) {
    throw StateError('P2P KCP handshake: expected Pong, got $typeStr');
  }
  print('P2P KCP handshake: received Pong');
}

/// P2P as **server** (KCP listener): punch hole, report addr, accept KCP, create yamux.
/// Matches Go's MakeP2PSessionAsServer: only server sends hole punch.
Future<void> handleP2PAsServer(
  dynamic stream,
  ReqNewP2PCtrlAsServer msg,
  TokenClaims token,
  String tokenStr,
) async {
  if (token.udpApiPort == 0) {
    print('P2P server: udpApiPort is 0, cannot proceed');
    await stream.close();
    return;
  }

  try {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final localPort = socket.port;

    final (extIp, extPort) = await _getExternalAddr(socket, token);

    await _sendHolePunch(
      socket,
      msg.externalIp,
      msg.externalPort,
      msg.intranetIp,
      msg.intranetPort,
    );

    writeMsg(stream, 'UDPAddr',
        UDPAddr(ip: extIp, port: extPort, zone: '').toMap());
    await stream.close();

    socket.close();
    await Future.delayed(const Duration(seconds: 1));

    print('starting KCP listener on port $localPort for P2P');
    final kcpStream = await acceptKcpConnection(localPort,
        timeout: const Duration(seconds: 10), useFec: true);

    await _kcpHandshakeServer(kcpStream);

    final session = kcpStream.toYamuxSession(isServer: true);
    print('P2P yamux session created (server side)');
    await handleSession(session, tokenStr);
  } catch (e) {
    print('P2P server session failed: $e');
  }
}

/// P2P as **client** (KCP dial): report addr, wait OK, dial KCP, create yamux.
/// Matches Go's MakeP2PSessionAsClient: no hole punch on client side.
Future<void> handleP2PAsClient(
  dynamic stream,
  ReqNewP2PCtrlAsClient msg,
  TokenClaims token,
  String tokenStr,
) async {
  if (token.udpApiPort == 0) {
    print('P2P client: udpApiPort is 0, cannot proceed');
    await stream.close();
    return;
  }

  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);

    final (extIp, extPort) = await _getExternalAddr(socket, token);

    writeMsg(stream, 'UDPAddr',
        UDPAddr(ip: extIp, port: extPort, zone: '').toMap());

    final (typeStr, resp) = await readMsg(stream)
        .timeout(const Duration(seconds: 10));
    if (resp is! OK) {
      throw StateError('expected OK from server, got $typeStr');
    }
    print('received OK, proceeding with KCP connection');

    final peerAddr = InternetAddress(msg.externalIp);
    print('connecting KCP to peer ${msg.externalIp}:${msg.externalPort}');
    final kcpStream = dialKcp(socket, peerAddr, msg.externalPort,
        useFec: true);

    await Future.delayed(const Duration(seconds: 1));

    await _kcpHandshakeClient(kcpStream);

    final session = kcpStream.toYamuxSession(isServer: true);
    print('P2P yamux session created (client side)');
    await handleSession(session, tokenStr);
  } catch (e) {
    print('P2P client session failed: $e');
  }
}
