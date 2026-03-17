import 'dart:convert';
import 'dart:typed_data';
import '../models.dart';

/// Read a length-prefixed block from any stream that has readExactly().
/// Works with both YamuxStream and RawSocketStream.
Future<Uint8List> _readLenPrefixed(dynamic stream) async {
  final lenBuf = await stream.readExactly(4) as Uint8List;
  final bd = ByteData.sublistView(lenBuf);
  final len = bd.getUint32(0, Endian.big);
  if (len == 0) return Uint8List(0);
  if (len > 8 * 1024 * 1024) {
    throw StateError('Message too large: $len bytes');
  }
  return await stream.readExactly(len) as Uint8List;
}

/// Write a length-prefixed block to any stream that has write().
void _writeLenPrefixed(dynamic stream, Uint8List data) {
  final lenBuf = ByteData(4);
  lenBuf.setUint32(0, data.length, Endian.big);
  stream.write(lenBuf.buffer.asUint8List());
  if (data.isNotEmpty) {
    stream.write(data);
  }
}

/// Read a typed message from a stream (YamuxStream or RawSocketStream).
/// Returns (typeString, parsedMessage) where typeString is the Go wire type.
Future<(String, Object?)> readMsg(dynamic stream) async {
  final typeBuf = await _readLenPrefixed(stream);
  final typeStr = utf8.decode(typeBuf);

  final bodyBuf = await _readLenPrefixed(stream);
  Map<String, dynamic> data = {};
  if (bodyBuf.isNotEmpty) {
    final bodyStr = utf8.decode(bodyBuf);
    if (bodyStr.isNotEmpty) {
      data = json.decode(bodyStr) as Map<String, dynamic>;
    }
  }

  final parsed = parseMessage(typeStr, data);
  return (typeStr, parsed);
}

/// Write a typed message to a stream (YamuxStream or RawSocketStream).
/// [typeName] is the local type name (e.g., 'Pong'), auto-converted to Go wire format.
void writeMsg(dynamic stream, String typeName, Map<String, dynamic> data) {
  final goType = typeStringMap[typeName] ?? 'models.$typeName';
  final typeBytes = Uint8List.fromList(utf8.encode(goType));
  _writeLenPrefixed(stream, typeBytes);

  final bodyStr = json.encode(data);
  final bodyBytes = Uint8List.fromList(utf8.encode(bodyStr));
  _writeLenPrefixed(stream, bodyBytes);
}

/// Write a message over a raw Socket (for login messages before yamux is established).
void writeMsgToSocket(dynamic sink, String typeName, Map<String, dynamic> data) {
  final goType = typeStringMap[typeName] ?? 'models.$typeName';
  final typeBytes = Uint8List.fromList(utf8.encode(goType));
  final bodyStr = json.encode(data);
  final bodyBytes = Uint8List.fromList(utf8.encode(bodyStr));

  final lenBuf1 = ByteData(4);
  lenBuf1.setUint32(0, typeBytes.length, Endian.big);
  sink.add(lenBuf1.buffer.asUint8List());
  sink.add(typeBytes);

  final lenBuf2 = ByteData(4);
  lenBuf2.setUint32(0, bodyBytes.length, Endian.big);
  sink.add(lenBuf2.buffer.asUint8List());
  sink.add(bodyBytes);
}
