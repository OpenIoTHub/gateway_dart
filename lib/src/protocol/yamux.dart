import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// Yamux protocol constants (wire-compatible with HashiCorp yamux / libp2p go-yamux)
const int _protoVersion = 0;
const int _headerSize = 12;
const int _initialStreamWindow = 256 * 1024; // 256KB

class _MsgType {
  static const int data = 0;
  static const int windowUpdate = 1;
  static const int ping = 2;
  static const int goAway = 3;
}

class _Flag {
  static const int syn = 1;
  static const int ack = 2;
  static const int fin = 4;
  static const int rst = 8;
}

class _Header {
  final int version;
  final int type;
  final int flags;
  final int streamID;
  final int length;
  _Header(this.version, this.type, this.flags, this.streamID, this.length);
}

Uint8List _encodeHeader(int type, int flags, int streamID, int length) {
  final buf = ByteData(_headerSize);
  buf.setUint8(0, _protoVersion);
  buf.setUint8(1, type);
  buf.setUint16(2, flags, Endian.big);
  buf.setUint32(4, streamID, Endian.big);
  buf.setUint32(8, length, Endian.big);
  return buf.buffer.asUint8List();
}

_Header _decodeHeader(Uint8List buf) {
  final bd = ByteData.sublistView(buf);
  return _Header(
    bd.getUint8(0),
    bd.getUint8(1),
    bd.getUint16(2, Endian.big),
    bd.getUint32(4, Endian.big),
    bd.getUint32(8, Endian.big),
  );
}

// --- Async Queue ---

class _AsyncQueue<T> {
  final _items = <T>[];
  final _waiters = <Completer<T>>[];
  bool _closed = false;

  void add(T item) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(item);
    } else {
      _items.add(item);
    }
  }

  Future<T> next() {
    if (_items.isNotEmpty) {
      return Future.value(_items.removeAt(0));
    }
    if (_closed) {
      return Future.error(StateError('Queue closed'));
    }
    final c = Completer<T>();
    _waiters.add(c);
    return c.future;
  }

  void close() {
    _closed = true;
    for (final w in _waiters) {
      if (!w.isCompleted) w.completeError(StateError('Queue closed'));
    }
    _waiters.clear();
  }
}

// --- Yamux Stream ---

class YamuxStream {
  final int id;
  final YamuxSession _session;

  final List<int> _readBuffer = [];
  final List<Completer<void>> _readWaiters = [];
  int _sendWindow = _initialStreamWindow;
  int _recvWindow = _initialStreamWindow; // tracked for flow control
  bool _remoteClosed = false;
  bool _localClosed = false;
  final List<Completer<void>> _sendWaiters = [];

  YamuxStream(this.id, this._session);

  bool get isClosed => _remoteClosed && _localClosed;

  void _onData(List<int> data) {
    _readBuffer.addAll(data);
    _recvWindow -= data.length;
    _notifyReaders();
    _sendWindowUpdateIfNeeded();
  }

  void _onRemoteClose() {
    _remoteClosed = true;
    _notifyReaders();
  }

  void _onReset() {
    _remoteClosed = true;
    _localClosed = true;
    _notifyReaders();
  }

  void _onSendWindowUpdate(int delta) {
    _sendWindow += delta;
    for (final w in _sendWaiters) {
      if (!w.isCompleted) w.complete();
    }
    _sendWaiters.clear();
  }

  void _notifyReaders() {
    for (final w in _readWaiters) {
      if (!w.isCompleted) w.complete();
    }
    _readWaiters.clear();
  }

  void _sendWindowUpdateIfNeeded() {
    const threshold = _initialStreamWindow ~/ 2;
    if (_recvWindow < threshold) {
      final delta = _initialStreamWindow - _recvWindow;
      _recvWindow += delta;
      _session._sendFrame(
          _MsgType.windowUpdate, 0, id, delta);
    }
  }

  Future<Uint8List> readExactly(int n) async {
    while (_readBuffer.length < n) {
      if (_remoteClosed && _readBuffer.length < n) {
        throw StateError('Stream closed by remote (need $n, have ${_readBuffer.length})');
      }
      final c = Completer<void>();
      _readWaiters.add(c);
      await c.future;
    }
    final result = Uint8List.fromList(_readBuffer.sublist(0, n));
    _readBuffer.removeRange(0, n);
    return result;
  }

  Future<Uint8List?> readAvailable() async {
    if (_readBuffer.isEmpty && !_remoteClosed) {
      final c = Completer<void>();
      _readWaiters.add(c);
      await c.future;
    }
    if (_readBuffer.isEmpty) return null;
    final result = Uint8List.fromList(_readBuffer);
    _readBuffer.clear();
    return result;
  }

  void write(List<int> data) {
    if (_localClosed) return;
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    // Send in chunks. Go yamux blocks when window is exhausted; Dart's sync
    // write cannot block, so we still send but cap each chunk to the window
    // or a max frame size to avoid overwhelming the receiver.
    const maxFrame = 64 * 1024;
    int offset = 0;
    while (offset < bytes.length) {
      final remaining = bytes.length - offset;
      int chunkLen = remaining > maxFrame ? maxFrame : remaining;
      if (_sendWindow > 0 && chunkLen > _sendWindow) {
        chunkLen = _sendWindow;
      }
      final chunk = Uint8List.sublistView(bytes, offset, offset + chunkLen);
      _session._writeStreamData(id, chunk);
      _sendWindow -= chunkLen;
      offset += chunkLen;
    }
  }

  Future<void> close() async {
    if (!_localClosed) {
      _localClosed = true;
      _session._sendFrame(_MsgType.data, _Flag.fin, id, 0);
    }
  }

  /// Expose as a Stream<List<int>> for piping
  Stream<List<int>> asStream() async* {
    while (true) {
      final data = await readAvailable();
      if (data == null) break;
      yield data;
    }
  }
}

// --- Transport Abstraction ---

/// Abstraction for underlying transport (Socket or YamuxStream adapter).
abstract class YamuxTransport {
  StreamSubscription listen(
    void Function(Uint8List data) onData, {
    void Function()? onDone,
    void Function(Object error)? onError,
    bool cancelOnError = false,
  });
  void add(List<int> data);
  Future<void> close();
}

/// Transport backed by a raw TCP Socket.
class SocketTransport implements YamuxTransport {
  final Socket _socket;
  SocketTransport(this._socket);

  @override
  StreamSubscription listen(
    void Function(Uint8List data) onData, {
    void Function()? onDone,
    void Function(Object error)? onError,
    bool cancelOnError = false,
  }) {
    return _socket.listen(onData,
        onDone: onDone, onError: onError, cancelOnError: cancelOnError);
  }

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  Future<void> close() => _socket.close();
}

/// Transport backed by a YamuxStream (for sub-sessions / nested yamux).
class YamuxStreamTransport implements YamuxTransport {
  final YamuxStream _stream;
  YamuxStreamTransport(this._stream);

  @override
  StreamSubscription listen(
    void Function(Uint8List data) onData, {
    void Function()? onDone,
    void Function(Object error)? onError,
    bool cancelOnError = false,
  }) {
    return _stream.asStream().listen(
      (data) => onData(data is Uint8List ? data : Uint8List.fromList(data)),
      onDone: onDone,
      onError: onError,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) => _stream.write(data);

  @override
  Future<void> close() => _stream.close();
}

// --- Yamux Session ---

class YamuxSession {
  final YamuxTransport _transport;
  final bool _isServer;
  final Map<int, YamuxStream> _streams = {};
  final _acceptQueue = _AsyncQueue<YamuxStream>();
  final List<int> _readBuffer = [];
  int _nextStreamID;
  bool _closed = false;
  StreamSubscription? _subscription;
  int _pingID = 0;
  Timer? _keepAliveTimer;

  YamuxSession._(this._transport, {required bool isServer})
      : _isServer = isServer,
        _nextStreamID = isServer ? 2 : 1 {
    _subscription = _transport.listen(
      _onData,
      onDone: _onDone,
      onError: _onError,
      cancelOnError: false,
    );
  }

  YamuxSession(Socket conn, {required bool isServer})
      : this._(SocketTransport(conn), isServer: isServer);

  factory YamuxSession.fromStream(YamuxStream stream, {required bool isServer}) {
    return YamuxSession._(YamuxStreamTransport(stream), isServer: isServer);
  }

  factory YamuxSession.fromTransport(YamuxTransport transport, {required bool isServer}) {
    return YamuxSession._(transport, isServer: isServer);
  }

  bool get isClosed => _closed;

  void _onData(Uint8List data) {
    _readBuffer.addAll(data);
    _processFrames();
  }

  void _onDone() {
    _close();
  }

  void _onError(Object error) {
    _close();
  }

  void _processFrames() {
    while (_readBuffer.length >= _headerSize) {
      final headerBytes = Uint8List.fromList(_readBuffer.sublist(0, _headerSize));
      final header = _decodeHeader(headerBytes);

      final payloadSize = (header.type == _MsgType.data) ? header.length : 0;
      if (_readBuffer.length < _headerSize + payloadSize) break;

      _readBuffer.removeRange(0, _headerSize);
      Uint8List? payload;
      if (payloadSize > 0) {
        payload = Uint8List.fromList(_readBuffer.sublist(0, payloadSize));
        _readBuffer.removeRange(0, payloadSize);
      }
      _handleFrame(header, payload);
    }
  }

  void _handleFrame(_Header header, Uint8List? payload) {
    // Handle SYN flag - new stream
    if (header.flags & _Flag.syn != 0) {
      if (!_streams.containsKey(header.streamID)) {
        final stream = YamuxStream(header.streamID, this);
        _streams[header.streamID] = stream;
        // Send ACK
        _sendFrame(_MsgType.windowUpdate, _Flag.ack, header.streamID,
            _initialStreamWindow);
        _acceptQueue.add(stream);
      }
    }

    switch (header.type) {
      case _MsgType.data:
        final stream = _streams[header.streamID];
        if (stream != null) {
          if (payload != null && payload.isNotEmpty) {
            stream._onData(payload);
          }
          if (header.flags & _Flag.fin != 0) {
            stream._onRemoteClose();
          }
          if (header.flags & _Flag.rst != 0) {
            stream._onReset();
            _streams.remove(header.streamID);
          }
        }
        break;

      case _MsgType.windowUpdate:
        final stream = _streams[header.streamID];
        if (stream != null) {
          stream._onSendWindowUpdate(header.length);
          if (header.flags & _Flag.fin != 0) {
            stream._onRemoteClose();
          }
          if (header.flags & _Flag.rst != 0) {
            stream._onReset();
            _streams.remove(header.streamID);
          }
        }
        break;

      case _MsgType.ping:
        if (header.flags & _Flag.ack == 0) {
          _sendFrame(_MsgType.ping, _Flag.ack, 0, header.length);
        }
        break;

      case _MsgType.goAway:
        _close();
        break;
    }
  }

  void _sendFrame(int type, int flags, int streamID, int length) {
    if (_closed) return;
    try {
      _transport.add(_encodeHeader(type, flags, streamID, length));
    } catch (_) {
      _close();
    }
  }

  void _writeStreamData(int streamID, Uint8List data) {
    if (_closed) return;
    try {
      _transport.add(_encodeHeader(_MsgType.data, 0, streamID, data.length));
      _transport.add(data);
    } catch (_) {
      _close();
    }
  }

  Future<YamuxStream> acceptStream() {
    if (_closed) {
      return Future.error(StateError('Session closed'));
    }
    return _acceptQueue.next();
  }

  /// Open a new stream from this side (used for client-initiated streams).
  YamuxStream openStream() {
    final id = _nextStreamID;
    _nextStreamID += 2;
    final stream = YamuxStream(id, this);
    _streams[id] = stream;
    _sendFrame(_MsgType.data, _Flag.syn, id, 0);
    return stream;
  }

  /// Send a keepalive ping.
  void ping() {
    _pingID++;
    _sendFrame(_MsgType.ping, 0, 0, _pingID);
  }

  bool get isServer => _isServer;

  Future<void> close() async {
    if (!_closed) {
      _sendFrame(_MsgType.goAway, 0, 0, 0);
    }
    _close();
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _keepAliveTimer?.cancel();
    _subscription?.cancel();
    _acceptQueue.close();
    for (final stream in _streams.values) {
      stream._onReset();
    }
    _streams.clear();
    try {
      _transport.close();
    } catch (_) {}
  }
}

// --- Raw Socket Stream Adapter ---

/// Wraps a raw Socket to expose the same interface as YamuxStream.
/// Used for work connections where messages are sent directly on TCP (no yamux).
class RawSocketStream {
  final Socket _socket;
  final List<int> _readBuffer = [];
  final List<Completer<void>> _readWaiters = [];
  bool _closed = false;
  late final StreamSubscription _subscription;

  RawSocketStream(this._socket) {
    _subscription = _socket.listen(
      (data) {
        _readBuffer.addAll(data);
        _notifyReaders();
      },
      onDone: () {
        _closed = true;
        _notifyReaders();
      },
      onError: (_) {
        _closed = true;
        _notifyReaders();
      },
    );
  }

  bool get isClosed => _closed;

  void _notifyReaders() {
    for (final w in _readWaiters) {
      if (!w.isCompleted) w.complete();
    }
    _readWaiters.clear();
  }

  Future<Uint8List> readExactly(int n) async {
    while (_readBuffer.length < n) {
      if (_closed && _readBuffer.length < n) {
        throw StateError('Connection closed (need $n, have ${_readBuffer.length})');
      }
      final c = Completer<void>();
      _readWaiters.add(c);
      await c.future;
    }
    final result = Uint8List.fromList(_readBuffer.sublist(0, n));
    _readBuffer.removeRange(0, n);
    return result;
  }

  Future<Uint8List?> readAvailable() async {
    if (_readBuffer.isEmpty && !_closed) {
      final c = Completer<void>();
      _readWaiters.add(c);
      await c.future;
    }
    if (_readBuffer.isEmpty) return null;
    final result = Uint8List.fromList(_readBuffer);
    _readBuffer.clear();
    return result;
  }

  void write(List<int> data) {
    if (_closed) return;
    _socket.add(data);
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      await _subscription.cancel();
      try {
        await _socket.close();
      } catch (_) {}
    }
  }

  Stream<List<int>> asStream() async* {
    while (true) {
      final data = await readAvailable();
      if (data == null) break;
      yield data;
    }
  }

  /// Transfer ownership of the underlying socket and remaining buffer
  /// to create a YamuxSession. After calling this, the RawSocketStream
  /// must not be used anymore.
  YamuxSession toYamuxSession({required bool isServer}) {
    _subscription.pause();
    final remaining = List<int>.from(_readBuffer);
    _readBuffer.clear();
    _closed = true;
    final transport = BufferedSocketTransport(_socket, remaining, _subscription);
    return YamuxSession._(transport, isServer: isServer);
  }
}

/// Transport that feeds initial buffered data, then resumes the existing
/// subscription. Used when transitioning from raw message reading to yamux
/// on the same socket. Reuses the paused StreamSubscription to avoid
/// re-listening on a single-subscription Socket stream.
class BufferedSocketTransport implements YamuxTransport {
  final Socket _socket;
  final List<int> _initialBuffer;
  final StreamSubscription _existingSubscription;

  BufferedSocketTransport(this._socket, this._initialBuffer, this._existingSubscription);

  @override
  StreamSubscription listen(
    void Function(Uint8List data) onData, {
    void Function()? onDone,
    void Function(Object error)? onError,
    bool cancelOnError = false,
  }) {
    _existingSubscription.onData((data) => onData(data as Uint8List));
    _existingSubscription.onDone(onDone);
    _existingSubscription.onError(onError);

    if (_initialBuffer.isNotEmpty) {
      scheduleMicrotask(() {
        onData(Uint8List.fromList(_initialBuffer));
        _initialBuffer.clear();
        _existingSubscription.resume();
      });
    } else {
      _existingSubscription.resume();
    }
    return _existingSubscription;
  }

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  Future<void> close() => _socket.close();
}

/// Create a yamux session in server mode (gateway acts as server)
YamuxSession createServerSession(Socket conn) {
  return YamuxSession(conn, isServer: true);
}

/// Create a yamux session in client mode
YamuxSession createClientSession(Socket conn) {
  return YamuxSession(conn, isServer: false);
}

/// Create a yamux sub-session over an existing yamux stream (for NewSubSession)
YamuxSession createSubSession(YamuxStream stream, {required bool isServer}) {
  return YamuxSession.fromStream(stream, isServer: isServer);
}
