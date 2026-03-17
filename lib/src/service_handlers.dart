import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:multicast_dns/multicast_dns.dart';
import 'protocol/msgio.dart';
import 'models.dart';
import 'utils.dart';
import 'config.dart' as config;

/// Dispatch a NewService message to the appropriate handler.
Future<void> serviceHdl(dynamic stream, NewService service) async {
  switch (service.type) {
    case 'tap':
    case 'tun':
      print('TAP/TUN: Dart 版暂不支持虚拟网卡');
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: 'TAP/TUN not supported in Dart version').toMap());
      await stream.close();
      break;
    case 'mDNSFind':
      await _findAllmDNS(stream, service);
      break;
    case 'scanPort':
      await _scanPort(stream, service);
      break;
    case 'ListenMulticastUDP':
      await _listenMulticastUDP(stream, service);
      break;
    case 'GetSystemStatus':
      await _getSystemStatus(stream, service);
      break;
    case 'GetIPv6Addr':
      await _getIPv6Addr(stream, service);
      break;
    default:
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: 'Unknown service type').toMap());
      await stream.close();
  }
}

/// Check TCP/UDP/TLS port reachability. Used by handle.dart directly.
Future<(int, String)> checkTcpUdpTls(String connType, String addr) async {
  try {
    final parts = _parseAddr(addr);
    switch (connType) {
      case 'tcp':
        final sock = await Socket.connect(parts.$1, parts.$2,
            timeout: const Duration(seconds: 1));
        await sock.close();
        return (0, '');
      case 'udp':
        final sock = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4, 0);
        sock.send([0], InternetAddress(parts.$1), parts.$2);
        await Future.delayed(const Duration(seconds: 1));
        sock.close();
        return (0, '');
      case 'tls':
        final sock = await SecureSocket.connect(parts.$1, parts.$2,
            timeout: const Duration(seconds: 1));
        await sock.close();
        return (0, '');
      default:
        return (1, 'type not support');
    }
  } catch (e) {
    return (1, e.toString());
  }
}

// --- Port Scan ---

Future<void> _scanPort(dynamic stream, NewService service) async {
  try {
    final cfg = ScanPort.fromMap(json.decode(service.config));
    final openPorts = <int>[];
    const batchSize = 100;

    for (int i = cfg.startPort; i <= cfg.endPort; i += batchSize) {
      final end = (i + batchSize - 1).clamp(cfg.startPort, cfg.endPort);
      final futures = <Future<int>>[];
      for (int port = i; port <= end; port++) {
        futures.add(_checkPort(cfg.host, port));
      }
      final results = await Future.wait(futures);
      for (final p in results) {
        if (p > 0) openPorts.add(p);
      }
    }

    openPorts.sort();
    writeMsg(stream, 'JsonResponse',
        JsonResponse(code: 0, msg: 'Success', result: json.encode(openPorts)).toMap());
  } catch (e) {
    print('端口扫描失败: $e');
    try {
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: e.toString()).toMap());
    } catch (_) {}
  }
}

Future<int> _checkPort(String host, int port) async {
  try {
    final sock = await Socket.connect(host, port,
        timeout: const Duration(milliseconds: 500));
    await sock.close();
    return port;
  } catch (_) {
    return 0;
  }
}

// --- System Status ---

Future<void> _getSystemStatus(dynamic stream, NewService service) async {
  final statMap = <String, dynamic>{};

  statMap['hosts'] = {
    'uptime': 0,
    'bootTime': 0,
    'procs': 0,
    'os': Platform.operatingSystem,
    'platform': Platform.operatingSystem,
    'platformVersion': Platform.operatingSystemVersion,
    'kernelArch': _getArch(),
    'kernelVersion': Platform.version,
  };

  // Memory info (basic, from ProcessInfo)
  final rss = ProcessInfo.currentRss;
  final maxRss = ProcessInfo.maxRss;
  statMap['mems'] = {
    'total': maxRss,
    'available': maxRss - rss,
    'used': rss,
    'free': maxRss - rss,
    'usedPercent': maxRss > 0 ? (rss / maxRss) * 100 : 0,
    'buffers': 0,
    'shared': 0,
    'cached': 0,
  };

  statMap['cpus'] = [
    {'cpu': 1, 'cores': Platform.numberOfProcessors, 'modelName': Platform.operatingSystem}
  ];

  // Network IO (basic from interfaces)
  final interfaces = await NetworkInterface.list();
  final ioArr = <Map<String, dynamic>>[];
  for (final iface in interfaces) {
    ioArr.add({
      'ioName': iface.name,
      'bytesSent': 0,
      'bytesRecv': 0,
      'packetsSent': 0,
      'packetsRecv': 0,
    });
  }
  statMap['ios'] = ioArr;

  statMap['disks'] = <Map<String, dynamic>>[];
  statMap['code'] = 0;
  statMap['message'] = 'success';

  writeMsg(stream, 'JsonResponse',
      JsonResponse(code: 0, msg: 'Success', result: json.encode(statMap)).toMap());
}

// --- mDNS Find ---

Future<void> _findAllmDNS(dynamic stream, NewService service) async {
  try {
    final cfg = FindmDNS.fromMap(json.decode(service.config));
    final rst = <Map<String, dynamic>>[];

    // Step 1: Perform mDNS network discovery first (matching Go order)
    try {
      final client = MDnsClient();
      await client.start();
      final searchService = cfg.service.isNotEmpty ? cfg.service : '_http._tcp';

      await for (final ptr in client.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(searchService))) {
        final srvRecords = await client
            .lookup<SrvResourceRecord>(
                ResourceRecordQuery.service(ptr.domainName))
            .toList();
        for (final srv in srvRecords) {
          final ipv4List = <String>[];
          final ipv6List = <String>[];
          await for (final ip in client.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(srv.target))) {
            ipv4List.add(ip.address.address);
          }
          await for (final ip in client.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv6(srv.target))) {
            ipv6List.add(ip.address.address);
          }

          rst.add(MDNSResult(
            instance: ptr.domainName,
            service: searchService,
            domain: cfg.domain,
            hostName: srv.target,
            port: srv.port,
            addrIPv4: ipv4List,
            addrIPv6: ipv6List,
          ).toMap());
        }
      }
      client.stop();
    } catch (e) {
      print('mDNS 网络发现失败: $e');
    }

    // Step 2: Append locally registered services (Go appends all without filtering)
    final registeredServices = getRegisteredServices();
    if (cfg.service == '_services._dns-sd._udp') {
      final registeredTypes = <String>{};
      for (final svc in registeredServices) {
        if (!registeredTypes.contains(svc.service)) {
          rst.add(MDNSResult(
            instance: '${svc.service}.local',
            service: '_services._dns-sd._udp',
            domain: 'local',
          ).toMap());
          registeredTypes.add(svc.service);
        }
      }
    } else {
      for (final svc in registeredServices) {
        rst.add(svc.toMap());
      }
    }

    writeMsg(stream, 'JsonResponse',
        JsonResponse(code: 0, msg: 'Success', result: json.encode(rst)).toMap());
  } catch (e) {
    print('mDNS 发现失败: $e');
    try {
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: e.toString()).toMap());
    } catch (_) {}
  }
}

// --- Listen Multicast UDP ---

Future<void> _listenMulticastUDP(dynamic stream, NewService service) async {
  try {
    final parts = _parseAddr(service.config);
    final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4, parts.$2, reuseAddress: true);
    try {
      sock.joinMulticast(InternetAddress(parts.$1));
    } catch (e) {
      print('加入组播组失败: $e');
    }

    sock.listen((event) {
      if (event == RawSocketEvent.read) {
        final dg = sock.receive();
        if (dg != null) {
          try {
            stream.write(dg.data);
          } catch (_) {}
        }
      }
    }, onDone: () => stream.close());

    // stream -> multicast
    () async {
      try {
        while (!stream.isClosed) {
          final data = await stream.readAvailable();
          if (data == null) break;
          sock.send(data, InternetAddress(parts.$1), parts.$2);
        }
      } catch (_) {}
      sock.close();
    }();
  } catch (e) {
    print('组播 UDP 监听失败: $e');
    try {
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: e.toString()).toMap());
      await stream.close();
    } catch (_) {}
  }
}

// --- Get IPv6 Address ---

Future<void> _getIPv6Addr(dynamic stream, NewService service) async {
  try {
    Ipv6ClientHandleTask? remoteCfg;
    try {
      remoteCfg = Ipv6ClientHandleTask.fromMap(json.decode(service.config));
    } catch (e) {
      print('解析 IPv6 配置失败: $e');
      try {
        writeMsg(stream, 'JsonResponse',
            JsonResponse(code: 1, msg: 'Failed', result: e.toString()).toMap());
        await stream.close();
      } catch (_) {}
      return;
    }
    clientTaskChan.send(remoteCfg);

    final ipv6Addr = await _getPublicIPv6();
    final ipv6Info = Ipv6ClientHandleTask(
      ipv6AddrIp: ipv6Addr,
      ipv6AddrPort: config.ipv6ListenTcpHandlePort,
    );

    writeMsg(stream, 'JsonResponse',
        JsonResponse(code: 0, msg: 'Success', result: json.encode(ipv6Info.toMap())).toMap());
  } catch (e) {
    print('GetIPv6Addr 失败: $e');
    try {
      writeMsg(stream, 'JsonResponse',
          JsonResponse(code: 1, msg: 'Failed', result: e.toString()).toMap());
      await stream.close();
    } catch (_) {}
  }
}

// --- Helpers ---

Future<String> _getPublicIPv6() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv6,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (addr.type == InternetAddressType.IPv6 &&
            !addr.isLoopback &&
            !addr.isLinkLocal &&
            !addr.address.startsWith('fe80') &&
            !addr.address.startsWith('::1')) {
          return addr.address;
        }
      }
    }
  } catch (e) {
    print('获取公网IPv6地址失败: $e');
  }
  return '';
}

String _getArch() {
  return (0x7FFFFFFFFFFFFFFF > 0) ? 'amd64' : '386';
}

(String, int) _parseAddr(String addr) {
  if (addr.startsWith('[')) {
    final closeBracket = addr.indexOf(']');
    if (closeBracket == -1) return (addr, 80);
    final host = addr.substring(1, closeBracket);
    final rest = addr.substring(closeBracket + 1);
    if (rest.startsWith(':')) {
      return (host, int.tryParse(rest.substring(1)) ?? 80);
    }
    return (host, 80);
  }
  final lastColon = addr.lastIndexOf(':');
  if (lastColon == -1) return (addr, 80);
  return (
    addr.substring(0, lastColon),
    int.tryParse(addr.substring(lastColon + 1)) ?? 80
  );
}
