import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:qr/qr.dart';
import 'package:image/image.dart' as img;
import 'models.dart';

// --- Stream Join (bidirectional copy) ---

/// Join a stream (YamuxStream or RawSocketStream) with a Socket, copying data bidirectionally.
void joinStreamAndSocket(dynamic yamux, Socket socket) {
  // yamux -> socket
  () async {
    try {
      while (!yamux.isClosed) {
        final data = await yamux.readAvailable();
        if (data == null) break;
        socket.add(data);
      }
    } catch (_) {}
    try {
      await socket.close();
    } catch (_) {}
  }();

  // socket -> yamux
  socket.listen(
    (data) {
      try {
        yamux.write(data);
      } catch (_) {}
    },
    onDone: () => yamux.close(),
    onError: (_) => yamux.close(),
  );
}

/// Join a stream with a generic stream+sink pair.
void joinStreamAndDuplex(
  dynamic yamux,
  Stream<List<int>> input,
  void Function(List<int>) output,
  Future<void> Function() closeOutput,
) {
  // yamux -> output
  () async {
    try {
      while (!yamux.isClosed) {
        final data = await yamux.readAvailable();
        if (data == null) break;
        output(data);
      }
    } catch (_) {}
    try {
      await closeOutput();
    } catch (_) {}
  }();

  // input -> yamux
  input.listen(
    (data) {
      try {
        yamux.write(data);
      } catch (_) {}
    },
    onDone: () => yamux.close(),
    onError: (_) => yamux.close(),
  );
}

// --- Async Channel ---

class AsyncChannel<T> {
  final _items = <T>[];
  final _waiters = <Completer<T>>[];

  void send(T item) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(item);
    } else {
      _items.add(item);
    }
  }

  Future<T> receive() {
    if (_items.isNotEmpty) {
      return Future.value(_items.removeAt(0));
    }
    final c = Completer<T>();
    _waiters.add(c);
    return c.future;
  }
}

final clientTaskChan = AsyncChannel<Ipv6ClientHandleTask>();

// --- Service Registration ---

final List<MDNSResult> _registeredServices = [];

void registerService(
  String instance,
  String service,
  String domain,
  String hostname,
  int port,
  List<String> text,
  int ttl,
  List<String> addrIPv4,
  List<String> addrIPv6,
) {
  _registeredServices.add(MDNSResult(
    instance: instance,
    service: service,
    domain: domain,
    hostName: hostname,
    port: port,
    text: text,
    ttl: ttl,
    addrIPv4: addrIPv4,
    addrIPv6: addrIPv6,
  ));
}

List<MDNSResult> getRegisteredServices() {
  return List.from(_registeredServices);
}

// --- QR Code ---

const String gatewayQrByIdTemplate = 'https://iothub.cloud/a/g?id=%s';
const String gatewayQrByIdAndHostTemplate =
    'https://iothub.cloud/a/g?id=%s&host=%s';
const String stdHost = 'guonei.servers.iothub.cloud';

String getQrContentById(String id) =>
    gatewayQrByIdTemplate.replaceFirst('%s', id);

String getQrContentByIdAndHost(String id, String host) =>
    gatewayQrByIdAndHostTemplate
        .replaceFirst('%s', id)
        .replaceFirst('%s', host);

void displayQRCodeById(String id, String host) {
  String qrContent;
  if (host.isEmpty || host == stdHost) {
    qrContent = getQrContentById(id);
  } else {
    qrContent = getQrContentByIdAndHost(id, host);
  }

  try {
    final qr = QrCode.fromData(
      data: qrContent,
      errorCorrectLevel: QrErrorCorrectLevel.L,
    );
    final qrImage = QrImage(qr);
    final ascii = _qrToAscii(qrImage);
    print(
        'Use OpenIoTHub to scan the following QR code and add a gateway($id)');
    print(ascii);
    print(
        'If the above QR code cannot be scanned, please open the following link and scan the QR code in page:');
    if (host.isEmpty || host == stdHost) {
      print(
          'https://api.iot-manager.iothub.cloud/v1/displayGatewayQRCodeById?id=$id');
    } else {
      print(
          'https://api.iot-manager.iothub.cloud/v1/displayGatewayQRCodeById?id=$id&host=$host');
    }
  } catch (e) {
    print('QR code generation failed: $e');
    print('Visit: $qrContent');
  }
}

String _qrToAscii(QrImage qr) {
  final buf = StringBuffer();
  final size = qr.moduleCount;
  for (int y = 0; y < size; y += 2) {
    for (int x = 0; x < size; x++) {
      final top = qr.isDark(y, x);
      final bottom = (y + 1 < size) ? qr.isDark(y + 1, x) : false;
      if (top && bottom) {
        buf.write('█');
      } else if (top) {
        buf.write('▀');
      } else if (bottom) {
        buf.write('▄');
      } else {
        buf.write(' ');
      }
    }
    buf.writeln();
  }
  return buf.toString();
}

/// Generate QR code as PNG bytes for HTTP response (matches Go's image/png output).
Uint8List generateQrPng(String content) {
  final qr = QrCode.fromData(
    data: content,
    errorCorrectLevel: QrErrorCorrectLevel.L,
  );
  final qrImage = QrImage(qr);
  final size = qrImage.moduleCount;
  const scale = 8;
  const border = 4 * scale;
  final imgSize = size * scale + border * 2;

  final image = img.Image(width: imgSize, height: imgSize);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));

  for (int qy = 0; qy < size; qy++) {
    for (int qx = 0; qx < size; qx++) {
      if (qrImage.isDark(qy, qx)) {
        final px = border + qx * scale;
        final py = border + qy * scale;
        img.fillRect(image,
            x1: px, y1: py, x2: px + scale, y2: py + scale,
            color: img.ColorRgb8(0, 0, 0));
      }
    }
  }

  return Uint8List.fromList(img.encodePng(image));
}
