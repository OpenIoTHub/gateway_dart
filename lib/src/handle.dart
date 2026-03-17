import 'dart:async';
import 'protocol/yamux.dart';
import 'protocol/msgio.dart';
import 'models.dart';
import 'conn.dart' as conn;
import 'service_handlers.dart' as svc;
import 'login.dart' as login;
import 'gateway_manager.dart';
import 'config.dart' as config;
import 'p2p.dart' as p2p;

/// Handle a single stream: read message type and dispatch.
/// Accepts YamuxStream or RawSocketStream (for work connections).
Future<void> handleStream(dynamic stream, String tokenStr) async {
  try {
    TokenClaims? tokenModel;
    if (tokenStr.isNotEmpty) {
      try {
        tokenModel = decodeUnverifiedToken(tokenStr);
      } catch (e) {
        print('解析token失败: $e');
      }
    }

    final (typeStr, rawMsg) = await readMsg(stream);
    if (rawMsg == null) {
      print('未知的消息类型: $typeStr');
      await stream.close();
      return;
    }

    if (rawMsg is ConnectTCP) {
      print('处理TCP连接: ${rawMsg.targetIP}:${rawMsg.targetPort}');
      await conn.joinTCP(stream, rawMsg.targetIP, rawMsg.targetPort);
    } else if (rawMsg is ConnectSTCP) {
      print('处理STCP连接: ${rawMsg.targetIP}:${rawMsg.targetPort}');
      await conn.joinSTCP(stream, rawMsg.targetIP, rawMsg.targetPort);
    } else if (rawMsg is ConnectUDP) {
      print('处理UDP连接: ${rawMsg.targetIP}:${rawMsg.targetPort}');
      await conn.joinUDP(stream, rawMsg.targetIP, rawMsg.targetPort);
    } else if (rawMsg is ConnectWs) {
      print('处理WebSocket连接: ${rawMsg.targetUrl}');
      await conn.joinWs(stream, rawMsg.targetUrl, rawMsg.protocol, rawMsg.origin);
    } else if (rawMsg is ConnectWss) {
      print('处理WebSocket Secure连接: ${rawMsg.targetUrl}');
      await conn.joinWss(stream, rawMsg.targetUrl, rawMsg.protocol, rawMsg.origin);
    } else if (rawMsg is ConnectSSH) {
      print('处理SSH连接: ${rawMsg.targetIP}:${rawMsg.targetPort}');
      await conn.joinSSH(stream, rawMsg.targetIP, rawMsg.targetPort,
          rawMsg.userName, rawMsg.passWord);
    } else if (rawMsg is ConnectSerialPort) {
      print('处理串口连接');
      await conn.joinSerialPort(stream, rawMsg);
    } else if (rawMsg is NewService) {
      await svc.serviceHdl(stream, rawMsg);
    } else if (rawMsg is NewSubSession) {
      print('创建新的子会话');
      try {
        YamuxSession subSession;
        if (stream is YamuxStream) {
          subSession = createSubSession(stream, isServer: true);
        } else if (stream is RawSocketStream) {
          subSession = stream.toYamuxSession(isServer: true);
        } else {
          print('不支持的 stream 类型创建子会话: ${stream.runtimeType}');
          await stream.close();
          return;
        }
        unawaited(handleSession(subSession, tokenStr));
      } catch (e) {
        print('创建yamux子会话失败: $e');
        await stream.close();
      }
    } else if (rawMsg is RequestNewWorkConn) {
      print('服务器请求一个新的工作连接');
      await stream.close();
      _newWorkConn(tokenStr);
    } else if (rawMsg is Ping) {
      writeMsg(stream, 'Pong', Pong().toMap());
    } else if (rawMsg is CheckStatusRequest) {
      final (code, message) = await svc.checkTcpUdpTls(rawMsg.type, rawMsg.addr);
      writeMsg(stream, 'CheckStatusResponse',
          CheckStatusResponse(code: code, message: message).toMap());
      await stream.close();
    } else if (rawMsg is ReqNewP2PCtrlAsServer) {
      print('P2P as server: peer ${rawMsg.externalIp}:${rawMsg.externalPort}');
      if (tokenModel == null) {
        print('tokenModel为空，无法创建P2P会话');
        await stream.close();
        return;
      }
      unawaited(p2p.handleP2PAsServer(stream, rawMsg, tokenModel, tokenStr).catchError((e) {
        print('P2P server session failed: $e');
      }));
      return;
    } else if (rawMsg is ReqNewP2PCtrlAsClient) {
      print('P2P as client: peer ${rawMsg.externalIp}:${rawMsg.externalPort}');
      if (tokenModel == null) {
        print('tokenModel为空，无法创建P2P会话');
        await stream.close();
        return;
      }
      unawaited(p2p.handleP2PAsClient(stream, rawMsg, tokenModel, tokenStr).catchError((e) {
        print('P2P client session failed: $e');
      }));
      return;
    } else if (rawMsg is DeleteGatewayJwt) {
      print('收到删除网关JWT请求');
      _deleteGatewayJwt(tokenStr);
      await stream.close();
    } else {
      print('未知的消息类型: $typeStr');
      await stream.close();
    }
  } catch (e) {
    print('HandleStream 异常: $e');
    try {
      await stream.close();
    } catch (_) {}
  }
}

/// Accept and handle streams from a yamux session.
Future<void> handleSession(YamuxSession session, String tokenStr) async {
  _handleSession(session, tokenStr);
}

Future<void> _handleSession(YamuxSession session, String tokenStr) async {
  try {
    while (!session.isClosed) {
      final stream = await session.acceptStream();
      unawaited(handleStream(stream, tokenStr).catchError((e) {
        print('处理流失败: $e');
      }));
    }
  } catch (e) {
    if (!session.isClosed) {
      print('从session接受流失败: $e');
    }
  } finally {
    try {
      await session.close();
    } catch (_) {}
  }
}

/// Create a new work connection to the server.
/// In Go, HandleStream(conn, tokenStr) is called directly on raw TCP.
void _newWorkConn(String tokenStr) {
  if (tokenStr.isEmpty) {
    print('token为空，无法创建工作连接');
    return;
  }
  () async {
    try {
      final rawConn = await login.loginWorkConn(tokenStr);
      print('创建到服务端的工作连接成功');
      final stream = RawSocketStream(rawConn);
      handleStream(stream, tokenStr).catchError((e) {
        print('工作连接处理失败: $e');
      });
    } catch (e) {
      print('创建到服务端的工作连接失败: $e');
      return;
    }
  }();
}

/// Delete gateway JWT: remove token from config, stop session, and save config.
void _deleteGatewayJwt(String tokenStr) {
  if (tokenStr.isEmpty) return;
  try {
    final tokenModel = decodeUnverifiedToken(tokenStr);
    final runId = tokenModel.runId;

    try {
      gatewayManager.delServer(runId);
    } catch (e) {
      print('删除服务器会话失败: $e');
    }

    config.configMode.loginWithTokenMap.remove(runId);
    try {
      config.writeConfigFile(config.configMode, config.configFilePath);
    } catch (e) {
      print('保存配置文件失败: $e');
    }
    print('已删除网关JWT: $runId');
  } catch (e) {
    print('DeleteGatewayJwt 处理失败: $e');
  }
}
