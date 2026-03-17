import 'tasks.dart';
import 'http_server.dart';
import 'grpc_server.dart';

bool isLibrary = true;

/// Run the gateway client services (HTTP, gRPC, mDNS, tasks).
/// Can be called from both standalone and library mode.
void run() {
  _start();
}

void _start() {
  try {
    runTasks();
    startHTTP();
    startGRPC().catchError((e) {
      print('gRPC 启动失败: $e');
    });
  } catch (e) {
    print('gateway-dart panic: $e');
  }
}
