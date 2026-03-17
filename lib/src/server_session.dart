import 'dart:async';
import 'models.dart';
import 'protocol/yamux.dart';
import 'login.dart' as login;
import 'handle.dart' as handle;

/// Async mutex for single-threaded Dart (prevents concurrent async reentrance).
class _AsyncMutex {
  Completer<void>? _lock;

  Future<void> acquire() async {
    while (_lock != null) {
      await _lock!.future;
    }
    _lock = Completer<void>();
  }

  void release() {
    final prev = _lock;
    _lock = null;
    prev?.complete();
  }
}

class ServerSession {
  final String token;
  final TokenClaims tokenModel;

  YamuxSession? _session;
  Timer? _heartbeat;
  bool _quit = false;

  final _checkMutex = _AsyncMutex();
  final _loginMutex = _AsyncMutex();
  final _loopMutex = _AsyncMutex();

  ServerSession(this.token, this.tokenModel);

  void stop() {
    _quit = true;
    _heartbeat?.cancel();
    _heartbeat = null;
    if (_session != null && !_session!.isClosed) {
      _session!.close();
    }
  }

  Future<void> start() async {
    _quit = false;
    await _checkSessionStatus();
    _heartbeat = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        if (!_quit) {
          _checkSessionStatus().catchError((e) {
            print('心跳检查失败: $e');
          });
        }
      },
    );
  }

  Future<void> _loginServer() async {
    await _loginMutex.acquire();
    try {
      if (_session != null && !_session!.isClosed) return;
      if (_session != null) {
        try {
          await _session!.close();
        } catch (_) {}
        _session = null;
      }
      _session = await login.loginServer(token);
    } finally {
      _loginMutex.release();
    }
  }

  Future<void> _loopStream() async {
    await _loopMutex.acquire();
    try {
      while (true) {
        if (_session == null || _session!.isClosed) {
          print('session is nil or closed');
          break;
        }
        try {
          final stream = await _session!.acceptStream();
          handle.handleStream(stream, token).catchError((e) {
            print('处理流失败: $e');
          });
        } catch (e) {
          print('接受流失败: $e');
          if (_session != null) {
            try {
              await _session!.close();
            } catch (_) {}
          }
          break;
        }
      }
    } finally {
      _loopMutex.release();
    }
  }

  Future<void> _checkSessionStatus() async {
    await _checkMutex.acquire();
    try {
      if (_session == null || _session!.isClosed) {
        print('开始(重新)连接: ${tokenModel.runId} @ ${tokenModel.host}');
        try {
          await _loginServer();
        } catch (e) {
          print('检查会话状态时登录失败: $e');
          return;
        }
        unawaited(_loopStream().catchError((e) {
          print('循环接受流失败: $e');
        }));
      }
    } finally {
      _checkMutex.release();
    }
  }
}
