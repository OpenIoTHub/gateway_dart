import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'yamux.dart';

// KCP protocol constants (wire-compatible with skywind3000/kcp, xtaci/kcp-go)

const int _IKCP_RTO_NDL = 30;
const int _IKCP_RTO_MIN = 100;
const int _IKCP_RTO_DEF = 200;
const int _IKCP_RTO_MAX = 60000;

const int _IKCP_CMD_PUSH = 81;
const int _IKCP_CMD_ACK = 82;
const int _IKCP_CMD_WASK = 83;
const int _IKCP_CMD_WINS = 84;

const int _IKCP_ASK_SEND = 1;
const int _IKCP_ASK_TELL = 2;

const int _IKCP_WND_SND = 32;
const int _IKCP_WND_RCV = 128;
const int _IKCP_MTU_DEF = 1400;
const int _IKCP_ACK_FAST = 3;
const int _IKCP_INTERVAL = 100;
const int _IKCP_OVERHEAD = 24;
const int _IKCP_DEADLINK = 20;
const int _IKCP_THRESH_INIT = 2;
const int _IKCP_THRESH_MIN = 2;
const int _IKCP_PROBE_INIT = 7000;
const int _IKCP_PROBE_LIMIT = 120000;

// FEC (Forward Error Correction) constants – wire-compatible with kcp-go / kcpjs
const int _FEC_HEADER_SIZE = 6; // seqid(4) + flag(2)
const int _FEC_HEADER_SIZE_PLUS2 = 8; // + dataLen(2)
const int _FEC_TYPE_DATA = 0;
const int _FEC_TYPE_PARITY = 1;

int _ibound(int lower, int middle, int upper) {
  return min(max(lower, middle), upper);
}

int _itimediff(int later, int earlier) {
  return later - earlier;
}

class _KcpSegment {
  int conv = 0;
  int cmd = 0;
  int frg = 0;
  int wnd = 0;
  int ts = 0;
  int sn = 0;
  int una = 0;
  int resendts = 0;
  int rto = 0;
  int fastack = 0;
  int xmit = 0;
  Uint8List data = Uint8List(0);

  Uint8List encode() {
    final buf = ByteData(_IKCP_OVERHEAD);
    buf.setUint32(0, conv, Endian.little);
    buf.setUint8(4, cmd);
    buf.setUint8(5, frg);
    buf.setUint16(6, wnd, Endian.little);
    buf.setUint32(8, ts, Endian.little);
    buf.setUint32(12, sn, Endian.little);
    buf.setUint32(16, una, Endian.little);
    buf.setUint32(20, data.length, Endian.little);
    return buf.buffer.asUint8List();
  }

  static _KcpSegment decode(Uint8List buf, int offset) {
    final bd = ByteData.sublistView(buf, offset, offset + _IKCP_OVERHEAD);
    final seg = _KcpSegment();
    seg.conv = bd.getUint32(0, Endian.little);
    seg.cmd = bd.getUint8(4);
    seg.frg = bd.getUint8(5);
    seg.wnd = bd.getUint16(6, Endian.little);
    seg.ts = bd.getUint32(8, Endian.little);
    seg.sn = bd.getUint32(12, Endian.little);
    seg.una = bd.getUint32(16, Endian.little);
    return seg;
  }
}

/// Pure Dart KCP protocol implementation.
/// Port of skywind3000's ikcp.c, wire-compatible with kcp-go/tokio-kcp.
class Kcp {
  final int conv;
  int mtu = _IKCP_MTU_DEF;
  late int mss;
  int state = 0;

  int sndUna = 0;
  int sndNxt = 0;
  int rcvNxt = 0;

  int tsRecent = 0;
  int tsLastack = 0;
  int ssthresh = _IKCP_THRESH_INIT;

  int rxRttval = 0;
  int rxSrtt = 0;
  int rxRto = _IKCP_RTO_DEF;
  int rxMinrto = _IKCP_RTO_MIN;

  int sndWnd = _IKCP_WND_SND;
  int rcvWnd = _IKCP_WND_RCV;
  int rmtWnd = _IKCP_WND_RCV;
  int cwnd = 0;
  int probe = 0;

  int current = 0;
  int interval = _IKCP_INTERVAL;
  int tsFlush = _IKCP_INTERVAL;
  int xmit = 0;
  int nodelay = 0;
  bool updated = false;
  int tsProbe = 0;
  int probeWait = 0;
  int deadLink = _IKCP_DEADLINK;
  int incr = 0;
  bool ackNoDelay = false;

  final List<_KcpSegment> sndQueue = [];
  final List<_KcpSegment> rcvQueue = [];
  final List<_KcpSegment> sndBuf = [];
  final List<_KcpSegment> rcvBuf = [];
  final List<int> acklist = [];

  Uint8List buffer;
  int fastresend = 0;
  int nocwnd = 0;
  bool stream = false;

  void Function(Uint8List data)? output;

  Kcp(this.conv)
      : mss = _IKCP_MTU_DEF - _IKCP_OVERHEAD,
        buffer = Uint8List((_IKCP_MTU_DEF + _IKCP_OVERHEAD) * 3);

  int _peekSize() {
    if (rcvQueue.isEmpty) return -1;

    final seg = rcvQueue[0];
    if (seg.frg == 0) return seg.data.length;

    if (rcvQueue.length < seg.frg + 1) return -1;

    int length = 0;
    for (final s in rcvQueue) {
      length += s.data.length;
      if (s.frg == 0) break;
    }
    return length;
  }

  /// Receive data from KCP. Returns bytes received, or -1 if no data.
  int recv(Uint8List buf) {
    if (rcvQueue.isEmpty) return -1;

    final peeksize = _peekSize();
    if (peeksize < 0) return -1;
    if (peeksize > buf.length) return -2;

    final recover = rcvQueue.length >= rcvWnd;

    int offset = 0;
    int count = 0;
    for (final seg in List.of(rcvQueue)) {
      buf.setRange(offset, offset + seg.data.length, seg.data);
      offset += seg.data.length;
      count++;
      if (seg.frg == 0) break;
    }
    rcvQueue.removeRange(0, count);

    // move available data from rcv_buf -> rcv_queue
    _moveRcvBufToQueue();

    if (recover && rcvQueue.length < rcvWnd) {
      probe |= _IKCP_ASK_TELL;
    }

    return offset;
  }

  /// Send data through KCP.
  int send(Uint8List data) {
    if (data.isEmpty) return -1;

    int offset = 0;
    int length = data.length;

    if (stream) {
      if (sndQueue.isNotEmpty) {
        final old = sndQueue.last;
        if (old.data.length < mss) {
          final capacity = mss - old.data.length;
          final extend = min(length, capacity);
          final newData = Uint8List(old.data.length + extend);
          newData.setRange(0, old.data.length, old.data);
          newData.setRange(old.data.length, old.data.length + extend, data, offset);
          old.data = newData;
          old.frg = 0;
          offset += extend;
          length -= extend;
        }
      }
      if (length <= 0) return 0;
    }

    int count;
    if (length <= mss) {
      count = 1;
    } else {
      count = (length + mss - 1) ~/ mss;
    }
    if (count > 255) return -2;
    if (count == 0) count = 1;

    for (int i = 0; i < count; i++) {
      final size = min(mss, length);
      final seg = _KcpSegment();
      seg.data = Uint8List.fromList(data.sublist(offset, offset + size));
      seg.frg = stream ? 0 : (count - i - 1);
      sndQueue.add(seg);
      offset += size;
      length -= size;
    }

    return 0;
  }

  void _updateAck(int rtt) {
    if (rxSrtt == 0) {
      rxSrtt = rtt;
      rxRttval = rtt ~/ 2;
    } else {
      int delta = rtt - rxSrtt;
      if (delta < 0) delta = -delta;
      rxRttval = (3 * rxRttval + delta) ~/ 4;
      rxSrtt = (7 * rxSrtt + rtt) ~/ 8;
      if (rxSrtt < 1) rxSrtt = 1;
    }
    final int rto = rxSrtt + max(interval, 4 * rxRttval);
    rxRto = _ibound(rxMinrto, rto, _IKCP_RTO_MAX);
  }

  void _shrinkBuf() {
    if (sndBuf.isNotEmpty) {
      sndUna = sndBuf[0].sn;
    } else {
      sndUna = sndNxt;
    }
  }

  void _parseAck(int sn) {
    if (_itimediff(sn, sndUna) < 0 || _itimediff(sn, sndNxt) >= 0) return;
    sndBuf.removeWhere((seg) => seg.sn == sn);
  }

  void _parseUna(int una) {
    sndBuf.removeWhere((seg) => _itimediff(una, seg.sn) > 0);
  }

  void _parseFastack(int sn) {
    if (_itimediff(sn, sndUna) < 0 || _itimediff(sn, sndNxt) >= 0) return;
    for (final seg in sndBuf) {
      if (_itimediff(sn, seg.sn) < 0) {
        break;
      } else if (sn != seg.sn) {
        seg.fastack++;
      }
    }
  }

  void _parseData(_KcpSegment newseg) {
    final sn = newseg.sn;
    if (_itimediff(sn, rcvNxt + rcvWnd) >= 0 ||
        _itimediff(sn, rcvNxt) < 0) {
      return;
    }

    bool repeat = false;
    int insertIdx = rcvBuf.length;
    for (int i = rcvBuf.length - 1; i >= 0; i--) {
      if (rcvBuf[i].sn == sn) {
        repeat = true;
        break;
      }
      if (_itimediff(sn, rcvBuf[i].sn) > 0) {
        insertIdx = i + 1;
        break;
      }
      insertIdx = i;
    }

    if (!repeat) {
      rcvBuf.insert(insertIdx, newseg);
    }

    _moveRcvBufToQueue();
  }

  void _moveRcvBufToQueue() {
    while (rcvBuf.isNotEmpty) {
      final seg = rcvBuf[0];
      if (seg.sn == rcvNxt && rcvQueue.length < rcvWnd) {
        rcvBuf.removeAt(0);
        rcvQueue.add(seg);
        rcvNxt++;
      } else {
        break;
      }
    }
  }

  /// Feed raw UDP data into KCP for processing.
  int input(Uint8List data) {
    if (data.length < _IKCP_OVERHEAD) return -1;

    final prevUna = sndUna;
    int offset = 0;
    bool flag = false;
    int maxack = 0;

    while (true) {
      if (data.length - offset < _IKCP_OVERHEAD) break;

      final seg = _KcpSegment.decode(data, offset);
      offset += _IKCP_OVERHEAD;

      if (seg.conv != conv) return -1;

      final len = ByteData.sublistView(data, offset - 4, offset).getUint32(0, Endian.little);
      if (data.length - offset < len) return -2;

      if (seg.cmd != _IKCP_CMD_PUSH &&
          seg.cmd != _IKCP_CMD_ACK &&
          seg.cmd != _IKCP_CMD_WASK &&
          seg.cmd != _IKCP_CMD_WINS) {
        return -3;
      }

      rmtWnd = seg.wnd;
      _parseUna(seg.una);
      _shrinkBuf();

      if (seg.cmd == _IKCP_CMD_ACK) {
        if (_itimediff(current, seg.ts) >= 0) {
          _updateAck(_itimediff(current, seg.ts));
        }
        _parseAck(seg.sn);
        _shrinkBuf();
        if (!flag) {
          flag = true;
          maxack = seg.sn;
        } else if (_itimediff(seg.sn, maxack) > 0) {
          maxack = seg.sn;
        }
      } else if (seg.cmd == _IKCP_CMD_PUSH) {
        if (_itimediff(seg.sn, rcvNxt + rcvWnd) < 0) {
          acklist.addAll([seg.sn, seg.ts]);
          if (_itimediff(seg.sn, rcvNxt) >= 0) {
            final newseg = _KcpSegment();
            newseg.conv = seg.conv;
            newseg.cmd = seg.cmd;
            newseg.frg = seg.frg;
            newseg.wnd = seg.wnd;
            newseg.ts = seg.ts;
            newseg.sn = seg.sn;
            newseg.una = seg.una;
            if (len > 0) {
              newseg.data = Uint8List.fromList(data.sublist(offset, offset + len));
            }
            _parseData(newseg);
          }
        }
      } else if (seg.cmd == _IKCP_CMD_WASK) {
        probe |= _IKCP_ASK_TELL;
      } else if (seg.cmd == _IKCP_CMD_WINS) {
        // do nothing, rmtWnd already set above
      }

      offset += len;
    }

    if (flag) {
      _parseFastack(maxack);
    }

    if (_itimediff(sndUna, prevUna) > 0) {
      if (cwnd < rmtWnd) {
        final mss_ = mss;
        if (cwnd < ssthresh) {
          cwnd++;
          incr += mss_;
        } else {
          if (incr < mss_) incr = mss_;
          incr += (mss_ * mss_) ~/ incr + mss_ ~/ 16;
          if ((cwnd + 1) * mss_ <= incr) {
            cwnd = (incr + mss_ - 1) ~/ (mss_ > 0 ? mss_ : 1);
          }
        }
        if (cwnd > rmtWnd) {
          cwnd = rmtWnd;
          incr = rmtWnd * mss_;
        }
      }
    }

    if (ackNoDelay && acklist.isNotEmpty) {
      flush();
    }

    return 0;
  }

  void _output(Uint8List data) {
    if (data.isNotEmpty) {
      output?.call(Uint8List.fromList(data));
    }
  }

  /// Flush pending data. Called by update().
  void flush() {
    if (!updated) return;

    final seg = _KcpSegment();
    seg.conv = conv;
    seg.cmd = _IKCP_CMD_ACK;
    seg.wnd = _wndUnused();
    seg.una = rcvNxt;

    final bufWriter = BytesBuilder(copy: false);

    void flushBuffer() {
      if (bufWriter.length > 0) {
        _output(bufWriter.takeBytes());
      }
    }

    void makeSpace(int space) {
      if (bufWriter.length + space > mtu) {
        flushBuffer();
      }
    }

    // flush acknowledges
    for (int i = 0; i < acklist.length; i += 2) {
      makeSpace(_IKCP_OVERHEAD);
      seg.sn = acklist[i];
      seg.ts = acklist[i + 1];
      bufWriter.add(seg.encode());
    }
    acklist.clear();

    // probe window size
    if (rmtWnd == 0) {
      if (probeWait == 0) {
        probeWait = _IKCP_PROBE_INIT;
        tsProbe = current + probeWait;
      } else {
        if (_itimediff(current, tsProbe) >= 0) {
          probeWait = max(probeWait, _IKCP_PROBE_INIT);
          probeWait += probeWait ~/ 2;
          probeWait = min(probeWait, _IKCP_PROBE_LIMIT);
          tsProbe = current + probeWait;
          probe |= _IKCP_ASK_SEND;
        }
      }
    } else {
      tsProbe = 0;
      probeWait = 0;
    }

    if (probe & _IKCP_ASK_SEND != 0) {
      seg.cmd = _IKCP_CMD_WASK;
      makeSpace(_IKCP_OVERHEAD);
      bufWriter.add(seg.encode());
    }

    if (probe & _IKCP_ASK_TELL != 0) {
      seg.cmd = _IKCP_CMD_WINS;
      makeSpace(_IKCP_OVERHEAD);
      bufWriter.add(seg.encode());
    }
    probe = 0;

    // calculate window size
    var cwnd_ = min(sndWnd, rmtWnd);
    if (nocwnd == 0) {
      cwnd_ = min(cwnd, cwnd_);
    }

    // move data from snd_queue to snd_buf
    while (_itimediff(sndNxt, sndUna + cwnd_) < 0) {
      if (sndQueue.isEmpty) break;
      final newseg = sndQueue.removeAt(0);
      newseg.conv = conv;
      newseg.cmd = _IKCP_CMD_PUSH;
      newseg.wnd = seg.wnd;
      newseg.ts = current;
      newseg.sn = sndNxt++;
      newseg.una = rcvNxt;
      newseg.resendts = current;
      newseg.rto = rxRto;
      newseg.fastack = 0;
      newseg.xmit = 0;
      sndBuf.add(newseg);
    }

    // calculate resent
    final resent = fastresend > 0 ? fastresend : 0x7fffffff;
    final rtomin = nodelay == 0 ? (rxRto >> 3) : 0;

    bool lost = false;
    bool change = false;

    for (final segment in sndBuf) {
      bool needsend = false;
      if (segment.xmit == 0) {
        needsend = true;
        segment.xmit++;
        segment.rto = rxRto;
        segment.resendts = current + segment.rto + rtomin;
      } else if (_itimediff(current, segment.resendts) >= 0) {
        needsend = true;
        segment.xmit++;
        xmit++;
        if (nodelay == 0) {
          segment.rto += max(segment.rto, rxRto);
        } else {
          final step = nodelay < 2 ? segment.rto : rxRto;
          segment.rto += step ~/ 2;
        }
        segment.resendts = current + segment.rto;
        lost = true;
      } else if (segment.fastack >= resent) {
        if (segment.xmit <= fastresend || fastresend <= 0) {
          needsend = true;
          segment.xmit++;
          segment.fastack = 0;
          segment.resendts = current + segment.rto;
          change = true;
        }
      }

      if (needsend) {
        segment.ts = current;
        segment.wnd = seg.wnd;
        segment.una = rcvNxt;

        makeSpace(_IKCP_OVERHEAD + segment.data.length);
        bufWriter.add(segment.encode());
        if (segment.data.isNotEmpty) {
          bufWriter.add(segment.data);
        }

        if (segment.xmit >= deadLink) {
          state = -1;
        }
      }
    }

    flushBuffer();

    // update ssthresh
    if (change) {
      final inflight = sndNxt - sndUna;
      ssthresh = max(inflight ~/ 2, _IKCP_THRESH_MIN);
      cwnd = ssthresh + resent;
      incr = cwnd * mss;
    }

    if (lost) {
      ssthresh = max(cwnd_ ~/ 2, _IKCP_THRESH_MIN);
      cwnd = 1;
      incr = mss;
    }

    if (cwnd < 1) {
      cwnd = 1;
      incr = mss;
    }
  }

  /// Periodic update. Call every 10~100ms.
  void update(int currentMs) {
    current = currentMs;

    if (!updated) {
      updated = true;
      tsFlush = current;
    }

    var slap = _itimediff(current, tsFlush);
    if (slap > 10000 || slap < -10000) {
      tsFlush = current;
      slap = 0;
    }

    if (slap >= 0) {
      tsFlush += interval;
      if (_itimediff(current, tsFlush) >= 0) {
        tsFlush = current + interval;
      }
      flush();
    }
  }

  /// Returns when the next update() should be called (ms from current).
  int check(int currentMs) {
    if (!updated) return currentMs;

    var tsFlush_ = tsFlush;
    var tmPacket = 0x7fffffff;

    if (_itimediff(currentMs, tsFlush_) >= 10000 ||
        _itimediff(currentMs, tsFlush_) < -10000) {
      tsFlush_ = currentMs;
    }

    if (_itimediff(currentMs, tsFlush_) >= 0) return currentMs;

    var tmFlush = _itimediff(tsFlush_, currentMs);

    for (final seg in sndBuf) {
      final diff = _itimediff(seg.resendts, currentMs);
      if (diff <= 0) return currentMs;
      if (diff < tmPacket) tmPacket = diff;
    }

    var minimal = min(tmFlush, tmPacket);
    minimal = min(minimal, interval);
    return currentMs + minimal;
  }

  int _wndUnused() {
    if (rcvQueue.length < rcvWnd) {
      return rcvWnd - rcvQueue.length;
    }
    return 0;
  }

  // --- Configuration Methods ---

  void setNoDelay(int nodelay_, int interval_, int resend, int nc) {
    if (nodelay_ >= 0) {
      nodelay = nodelay_;
      rxMinrto = nodelay_ != 0 ? _IKCP_RTO_NDL : _IKCP_RTO_MIN;
    }
    if (interval_ >= 0) {
      interval = _ibound(10, interval_, 5000);
    }
    if (resend >= 0) {
      fastresend = resend;
    }
    if (nc >= 0) {
      nocwnd = nc;
    }
  }

  void setWndSize(int sndwnd, int rcvwnd) {
    if (sndwnd > 0) sndWnd = sndwnd;
    if (rcvwnd > 0) rcvWnd = max(rcvwnd, _IKCP_WND_RCV);
  }

  int setMtu(int mtu_) {
    if (mtu_ < 50 || mtu_ < _IKCP_OVERHEAD) return -1;
    mtu = mtu_;
    mss = mtu_ - _IKCP_OVERHEAD;
    buffer = Uint8List((mtu_ + _IKCP_OVERHEAD) * 3);
    return 0;
  }

  void setStreamMode(bool enabled) {
    stream = enabled;
  }
}

// ---------------------------------------------------------------------------
// KCP Session over UDP
// ---------------------------------------------------------------------------

/// Bidirectional stream built on KCP over a UDP socket.
/// Provides readExactly/write/close interface for msgio handshake,
/// then transfers ownership to YamuxSession via toYamuxSession().
class KcpStream {
  final RawDatagramSocket _socket;
  final InternetAddress _remoteAddr;
  final int _remotePort;
  final Kcp _kcp;
  final bool _useFec;
  int _fecSeqId = 0;

  final List<int> _readBuffer = [];
  final List<Completer<void>> _readWaiters = [];
  bool _closed = false;
  bool _transferred = false;
  Timer? _updateTimer;
  StreamSubscription<RawSocketEvent>? _subscription;

  void Function(Uint8List data)? _transportListener;
  void Function()? _transportOnDone;

  KcpStream._(
    this._socket,
    this._remoteAddr,
    this._remotePort,
    this._kcp, {
    bool useFec = false,
  }) : _useFec = useFec {
    _kcp.output = _udpOutput;
    _startReadLoop();
    _startUpdateLoop();
  }

  void _udpOutput(Uint8List data) {
    if (_closed) return;
    try {
      Uint8List packet;
      if (_useFec) {
        packet = Uint8List(_FEC_HEADER_SIZE_PLUS2 + data.length);
        final bd = ByteData.sublistView(packet);
        bd.setUint32(0, _fecSeqId & 0xFFFFFFFF, Endian.little);
        bd.setUint16(4, _FEC_TYPE_DATA, Endian.little);
        bd.setUint16(6, data.length, Endian.little);
        packet.setRange(_FEC_HEADER_SIZE_PLUS2, packet.length, data);
        _fecSeqId++;
      } else {
        packet = data;
      }
      _socket.send(packet, _remoteAddr, _remotePort);
    } catch (e) {
      print('KCP UDP send error: $e');
    }
  }

  void _startReadLoop() {
    _subscription = _socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final datagram = _socket.receive();
        if (datagram != null && !_closed) {
          _feedRawPacket(datagram.data);
        }
      }
    });
  }

  void _feedRawPacket(Uint8List raw) {
    if (_useFec) {
      if (raw.length < _FEC_HEADER_SIZE_PLUS2) return;
      final bd = ByteData.sublistView(raw);
      final flag = bd.getUint16(4, Endian.little);
      if (flag == _FEC_TYPE_PARITY) return;
      final kcpData = Uint8List.sublistView(raw, _FEC_HEADER_SIZE_PLUS2);
      if (kcpData.isEmpty) return;
      _kcp.input(kcpData);
    } else {
      _kcp.input(raw);
    }
    _drainKcp();
  }

  void _startUpdateLoop() {
    _updateTimer = Timer.periodic(const Duration(milliseconds: 10), (_) {
      if (_closed) return;
      final now = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
      _kcp.update(now);
      _drainKcp();
    });
  }

  void _drainKcp() {
    while (true) {
      final size = _kcp._peekSize();
      if (size <= 0) break;
      final buf = Uint8List(size);
      final n = _kcp.recv(buf);
      if (n > 0) {
        final chunk = Uint8List.sublistView(buf, 0, n);
        if (_transferred && _transportListener != null) {
          _transportListener!(chunk);
        } else {
          _readBuffer.addAll(chunk);
          _notifyReaders();
        }
      }
    }
  }

  void _notifyReaders() {
    for (final w in _readWaiters) {
      if (!w.isCompleted) w.complete();
    }
    _readWaiters.clear();
  }

  bool get isClosed => _closed;

  Future<Uint8List> readExactly(int n) async {
    while (_readBuffer.length < n) {
      if (_closed && _readBuffer.length < n) {
        throw StateError('KCP stream closed (need $n, have ${_readBuffer.length})');
      }
      final c = Completer<void>();
      _readWaiters.add(c);
      await c.future;
    }
    final result = Uint8List.fromList(_readBuffer.sublist(0, n));
    _readBuffer.removeRange(0, n);
    return result;
  }

  void write(List<int> data) {
    if (_closed) return;
    _kcp.send(data is Uint8List ? data : Uint8List.fromList(data));
    final now = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
    _kcp.update(now);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _updateTimer?.cancel();
    await _subscription?.cancel();
    _notifyReaders();
    _transportOnDone?.call();
    _socket.close();
  }

  /// Transfer ownership to a YamuxSession. After this call, data flows
  /// directly to the yamux transport. Any remaining buffered data is
  /// flushed first (similar to RawSocketStream.toYamuxSession).
  YamuxSession toYamuxSession({required bool isServer}) {
    _transferred = true;
    final remaining = List<int>.from(_readBuffer);
    _readBuffer.clear();
    final transport = _KcpYamuxTransport(this, remaining);
    return YamuxSession.fromTransport(transport, isServer: isServer);
  }
}

/// YamuxTransport that wraps a KcpStream after ownership transfer.
/// Feeds initial buffered data, then streams new KCP data to yamux.
class _KcpYamuxTransport implements YamuxTransport {
  final KcpStream _kcpStream;
  final List<int> _initialBuffer;

  _KcpYamuxTransport(this._kcpStream, this._initialBuffer);

  @override
  StreamSubscription listen(
    void Function(Uint8List data) onData, {
    void Function()? onDone,
    void Function(Object error)? onError,
    bool cancelOnError = false,
  }) {
    _kcpStream._transportListener = onData;
    _kcpStream._transportOnDone = onDone;

    final controller = StreamController<Uint8List>();
    _kcpStream._transportListener = (data) {
      if (!controller.isClosed) controller.add(data);
    };
    _kcpStream._transportOnDone = () {
      if (!controller.isClosed) controller.close();
    };

    if (_initialBuffer.isNotEmpty) {
      scheduleMicrotask(() {
        if (!controller.isClosed) {
          controller.add(Uint8List.fromList(_initialBuffer));
          _initialBuffer.clear();
        }
      });
    }

    return controller.stream.listen(
      onData,
      onDone: onDone,
      onError: onError,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) {
    _kcpStream.write(data);
  }

  @override
  Future<void> close() => _kcpStream.close();
}

// ---------------------------------------------------------------------------
// KCP Listener / Dial
// ---------------------------------------------------------------------------

/// Apply the same KCP configuration as Go's SetYamuxConn.
/// When [useFec] is true, the MTU is reduced by the FEC header size so
/// the total UDP packet stays within 1350 bytes.
void configureKcp(Kcp kcp, {bool useFec = false}) {
  kcp.setStreamMode(true);
  kcp.setNoDelay(0, 100, 1, 1);
  kcp.setWndSize(128, 256);
  kcp.setMtu(useFec ? 1350 - _FEC_HEADER_SIZE_PLUS2 : 1350);
  kcp.ackNoDelay = true;
}

/// Accept one KCP connection on [localPort].
/// Returns a [KcpStream]. Waits up to [timeout] for the first packet.
/// When [useFec] is true, FEC headers (8 bytes) are stripped/added on I/O.
Future<KcpStream> acceptKcpConnection(
  int localPort, {
  Duration timeout = const Duration(seconds: 5),
  bool useFec = false,
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, localPort);

  final completer = Completer<Datagram>();
  Timer? timer;

  timer = Timer(timeout, () {
    if (!completer.isCompleted) {
      socket.close();
      completer.completeError(TimeoutException('KCP accept timed out'));
    }
  });

  late StreamSubscription<RawSocketEvent> sub;
  sub = socket.listen((event) {
    if (event == RawSocketEvent.read) {
      final datagram = socket.receive();
      if (datagram != null && !completer.isCompleted) {
        timer?.cancel();
        sub.cancel();
        completer.complete(datagram);
      }
    }
  });

  final firstDatagram = await completer.future;

  final minSize = useFec ? _FEC_HEADER_SIZE_PLUS2 + 4 : 4;
  if (firstDatagram.data.length < minSize) {
    socket.close();
    throw StateError('First KCP packet too small');
  }

  Uint8List firstKcpData;
  if (useFec) {
    final bd = ByteData.sublistView(firstDatagram.data);
    final flag = bd.getUint16(4, Endian.little);
    if (flag == _FEC_TYPE_PARITY) {
      socket.close();
      throw StateError('First KCP packet is a parity shard');
    }
    firstKcpData = Uint8List.sublistView(
        firstDatagram.data, _FEC_HEADER_SIZE_PLUS2);
  } else {
    firstKcpData = firstDatagram.data;
  }

  final conv = ByteData.sublistView(firstKcpData).getUint32(0, Endian.little);
  final kcp = Kcp(conv);
  configureKcp(kcp, useFec: useFec);

  final kcpStream = KcpStream._(
    socket,
    firstDatagram.address,
    firstDatagram.port,
    kcp,
    useFec: useFec,
  );

  kcp.input(firstKcpData);
  kcpStream._drainKcp();

  return kcpStream;
}

/// Create a KCP dial connection to [remoteHost]:[remotePort] using [socket].
/// Reuses the existing UDP socket to maintain NAT mapping.
/// When [useFec] is true, FEC headers (8 bytes) are stripped/added on I/O.
KcpStream dialKcp(
  RawDatagramSocket socket,
  InternetAddress remoteAddr,
  int remotePort, {
  bool useFec = false,
}) {
  final conv = Random().nextInt(0xFFFFFFFF);
  final kcp = Kcp(conv);
  configureKcp(kcp, useFec: useFec);

  return KcpStream._(socket, remoteAddr, remotePort, kcp, useFec: useFec);
}
