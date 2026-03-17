import 'models.dart';
import 'server_session.dart';

class GatewayCtl {
  final Map<String, ServerSession> _serverSessions = {};

  bool get logged => _serverSessions.isNotEmpty;

  Future<void> addServer(String token) async {
    final tokenModel = decodeUnverifiedToken(token);
    if (_serverSessions.containsKey(tokenModel.runId)) {
      throw StateError('runId ${tokenModel.runId} already exists');
    }
    final ss = ServerSession(token, tokenModel);
    _serverSessions[tokenModel.runId] = ss;
    await ss.start();
  }

  void delServer(String runId) {
    final session = _serverSessions[runId];
    if (session == null) {
      throw StateError('gateway uuid: $runId not found');
    }
    session.stop();
    _serverSessions.remove(runId);
  }

  (String gatewayUUID, String serverHost) getLoginInfo() {
    if (_serverSessions.isEmpty) {
      throw StateError('not logged in');
    }
    final entry = _serverSessions.entries.first;
    return (entry.key, entry.value.tokenModel.host);
  }
}

final gatewayManager = GatewayCtl();
