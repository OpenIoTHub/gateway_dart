import 'dart:convert';

// --- Config Types ---

class LogConfig {
  bool enableStdout;
  String logFilePath;

  LogConfig({this.enableStdout = true, this.logFilePath = ''});

  factory LogConfig.fromMap(Map<String, dynamic> map) => LogConfig(
        enableStdout: map['enablestdout'] ?? true,
        logFilePath: map['logfilepath'] ?? '',
      );

  Map<String, dynamic> toMap() => {
        'enablestdout': enableStdout,
        'logfilepath': logFilePath,
      };
}

class GatewayConfig {
  String gatewayUuid;
  LogConfig? logConfig;
  int httpServicePort;
  Map<String, String> loginWithTokenMap;

  GatewayConfig({
    this.gatewayUuid = '',
    this.logConfig,
    this.httpServicePort = 34323,
    Map<String, String>? loginWithTokenMap,
  }) : loginWithTokenMap = loginWithTokenMap ?? {};

  factory GatewayConfig.fromMap(Map<String, dynamic> map) => GatewayConfig(
        gatewayUuid: map['gatewayuuid']?.toString() ?? '',
        logConfig: map['logconfig'] != null
            ? LogConfig.fromMap(Map<String, dynamic>.from(map['logconfig']))
            : null,
        httpServicePort: map['http_service_port'] ?? 34323,
        loginWithTokenMap: map['loginwithtokenmap'] != null
            ? Map<String, String>.from(map['loginwithtokenmap'])
            : {},
      );

  Map<String, dynamic> toMap() => {
        'gatewayuuid': gatewayUuid,
        'logconfig': logConfig?.toMap(),
        'http_service_port': httpServicePort,
        'loginwithtokenmap': loginWithTokenMap,
      };
}

// --- JWT Token Claims ---

class TokenClaims {
  final String runId;
  final String host;
  final int tcpPort;
  final int kcpPort;
  final int tlsPort;
  final int grpcPort;
  final int udpApiPort;
  final int kcpApiPort;
  final List<String> permission;
  final Map<String, String> txts;

  TokenClaims({
    required this.runId,
    required this.host,
    this.tcpPort = 0,
    this.kcpPort = 0,
    this.tlsPort = 0,
    this.grpcPort = 0,
    this.udpApiPort = 0,
    this.kcpApiPort = 0,
    this.permission = const [],
    this.txts = const {},
  });

  factory TokenClaims.fromMap(Map<String, dynamic> map) => TokenClaims(
        runId: map['RunId']?.toString() ?? '',
        host: map['Host']?.toString() ?? '',
        tcpPort: map['TcpPort'] ?? 0,
        kcpPort: map['KcpPort'] ?? 0,
        tlsPort: map['TlsPort'] ?? 0,
        grpcPort: map['GrpcPort'] ?? 0,
        udpApiPort: map['UDPApiPort'] ?? 0,
        kcpApiPort: map['KCPApiPort'] ?? 0,
        permission: map['Permission'] != null
            ? List<String>.from(map['Permission'])
            : [],
        txts: map['Txts'] != null
            ? Map<String, String>.from(map['Txts'])
            : {},
      );
}

TokenClaims decodeUnverifiedToken(String tokenStr) {
  final parts = tokenStr.split('.');
  if (parts.length != 3) {
    throw FormatException('Invalid JWT token format');
  }
  var payload = parts[1];
  // Pad base64 string
  final remainder = payload.length % 4;
  if (remainder > 0) {
    payload += '=' * (4 - remainder);
  }
  final decoded = utf8.decode(base64Url.decode(payload));
  final map = json.decode(decoded) as Map<String, dynamic>;
  return TokenClaims.fromMap(map);
}

// --- Protocol Message Types ---
// Go wire format type strings -> local names

const Map<String, String> typeMap = {
  'models.GatewayLogin': 'GatewayLogin',
  'models.GatewayWorkConn': 'GatewayWorkConn',
  'models.OpenIoTHubLogin': 'OpenIoTHubLogin',
  'models.ConnectTCP': 'ConnectTCP',
  'models.ConnectSTCP': 'ConnectSTCP',
  'models.ConnectUDP': 'ConnectUDP',
  'models.ConnectSerialPort': 'ConnectSerialPort',
  'models.ConnectWs': 'ConnectWs',
  'models.ConnectWss': 'ConnectWss',
  'models.ConnectSSH': 'ConnectSSH',
  'models.NewSubSession': 'NewSubSession',
  'models.RemoteNetInfo': 'RemoteNetInfo',
  'models.ReqNewP2PCtrlAsServer': 'ReqNewP2PCtrlAsServer',
  'models.ReqNewP2PCtrlAsClient': 'ReqNewP2PCtrlAsClient',
  'models.CheckStatusRequest': 'CheckStatusRequest',
  'models.CheckStatusResponse': 'CheckStatusResponse',
  'models.NewService': 'NewService',
  'models.RequestNewWorkConn': 'RequestNewWorkConn',
  'models.Ping': 'Ping',
  'models.Pong': 'Pong',
  'models.OK': 'OK',
  'models.Error': 'ErrorMsg',
  'models.JsonResponse': 'JsonResponse',
  'models.DeleteGatewayJwt': 'DeleteGatewayJwt',
  'models.GetMyUDPPublicAddr': 'GetMyUDPPublicAddr',
  'models.UDPAddr': 'UDPAddr',
};

// Reverse: local name -> Go wire type string
final Map<String, String> typeStringMap = {
  for (final entry in typeMap.entries) entry.value: entry.key,
};

// --- Message Classes ---

class ConnectTCP {
  final String targetIP;
  final int targetPort;
  ConnectTCP({required this.targetIP, required this.targetPort});
  factory ConnectTCP.fromMap(Map<String, dynamic> m) => ConnectTCP(
        targetIP: m['TargetIP'] ?? '',
        targetPort: m['TargetPort'] ?? 0,
      );
}

class ConnectSTCP {
  final String targetIP;
  final int targetPort;
  ConnectSTCP({required this.targetIP, required this.targetPort});
  factory ConnectSTCP.fromMap(Map<String, dynamic> m) => ConnectSTCP(
        targetIP: m['TargetIP'] ?? '',
        targetPort: m['TargetPort'] ?? 0,
      );
}

class ConnectUDP {
  final String targetIP;
  final int targetPort;
  ConnectUDP({required this.targetIP, required this.targetPort});
  factory ConnectUDP.fromMap(Map<String, dynamic> m) => ConnectUDP(
        targetIP: m['TargetIP'] ?? '',
        targetPort: m['TargetPort'] ?? 0,
      );
}

class ConnectWs {
  final String targetUrl;
  final String protocol;
  final String origin;
  ConnectWs(
      {required this.targetUrl, this.protocol = '', this.origin = ''});
  factory ConnectWs.fromMap(Map<String, dynamic> m) => ConnectWs(
        targetUrl: m['TargetUrl'] ?? '',
        protocol: m['Protocol'] ?? '',
        origin: m['Origin'] ?? '',
      );
}

class ConnectWss {
  final String targetUrl;
  final String protocol;
  final String origin;
  ConnectWss({
    required this.targetUrl,
    this.protocol = '',
    this.origin = '',
  });
  factory ConnectWss.fromMap(Map<String, dynamic> m) => ConnectWss(
        targetUrl: m['TargetUrl'] ?? '',
        protocol: m['Protocol'] ?? '',
        origin: m['Origin'] ?? '',
      );
}

class ConnectSSH {
  final String targetIP;
  final int targetPort;
  final String userName;
  final String passWord;
  ConnectSSH({
    required this.targetIP,
    required this.targetPort,
    this.userName = '',
    this.passWord = '',
  });
  factory ConnectSSH.fromMap(Map<String, dynamic> m) => ConnectSSH(
        targetIP: m['TargetIP'] ?? '',
        targetPort: m['TargetPort'] ?? 0,
        userName: m['UserName'] ?? '',
        passWord: m['PassWord'] ?? '',
      );
}

class ConnectSerialPort {
  final String portName;
  final int baudRate;
  final int dataBits;
  final int stopBits;
  final int parityMode;
  ConnectSerialPort({
    required this.portName,
    this.baudRate = 9600,
    this.dataBits = 8,
    this.stopBits = 1,
    this.parityMode = 0,
  });
  factory ConnectSerialPort.fromMap(Map<String, dynamic> m) =>
      ConnectSerialPort(
        portName: m['PortName'] ?? '',
        baudRate: m['BaudRate'] ?? 9600,
        dataBits: m['DataBits'] ?? 8,
        stopBits: m['StopBits'] ?? 1,
        parityMode: m['ParityMode'] ?? 0,
      );
}

class NewService {
  final String type;
  final String config;
  NewService({required this.type, this.config = ''});
  factory NewService.fromMap(Map<String, dynamic> m) => NewService(
        type: m['Type'] ?? '',
        config: m['Config'] ?? '',
      );
}

class NewSubSession {
  NewSubSession();
  factory NewSubSession.fromMap(Map<String, dynamic> _) => NewSubSession();
}

class RequestNewWorkConn {
  RequestNewWorkConn();
  factory RequestNewWorkConn.fromMap(Map<String, dynamic> _) =>
      RequestNewWorkConn();
}

class Ping {
  Ping();
  factory Ping.fromMap(Map<String, dynamic> _) => Ping();
}

class Pong {
  Pong();
  Map<String, dynamic> toMap() => {};
}

class CheckStatusRequest {
  final String type;
  final String addr;
  CheckStatusRequest({required this.type, required this.addr});
  factory CheckStatusRequest.fromMap(Map<String, dynamic> m) =>
      CheckStatusRequest(
        type: m['Type'] ?? '',
        addr: m['Addr'] ?? '',
      );
}

class CheckStatusResponse {
  final int code;
  final String message;
  CheckStatusResponse({required this.code, this.message = ''});
  Map<String, dynamic> toMap() => {'Code': code, 'Message': message};
}

class JsonResponse {
  final int code;
  final String msg;
  final String result;
  JsonResponse({required this.code, this.msg = '', this.result = ''});
  factory JsonResponse.fromMap(Map<String, dynamic> m) => JsonResponse(
        code: m['Code'] ?? 0,
        msg: m['Msg']?.toString() ?? '',
        result: m['Result']?.toString() ?? '',
      );
  Map<String, dynamic> toMap() =>
      {'Code': code, 'Msg': msg, 'Result': result};
}

class DeleteGatewayJwt {
  DeleteGatewayJwt();
  factory DeleteGatewayJwt.fromMap(Map<String, dynamic> _) =>
      DeleteGatewayJwt();
}

class ReqNewP2PCtrlAsServer {
  final String intranetIp;
  final int intranetPort;
  final String externalIp;
  final int externalPort;
  ReqNewP2PCtrlAsServer({
    this.intranetIp = '',
    this.intranetPort = 0,
    this.externalIp = '',
    this.externalPort = 0,
  });
  factory ReqNewP2PCtrlAsServer.fromMap(Map<String, dynamic> m) =>
      ReqNewP2PCtrlAsServer(
        intranetIp: m['IntranetIp'] ?? '',
        intranetPort: m['IntranetPort'] ?? 0,
        externalIp: m['ExternalIp'] ?? '',
        externalPort: m['ExternalPort'] ?? 0,
      );
}

class ReqNewP2PCtrlAsClient {
  final String intranetIp;
  final int intranetPort;
  final String externalIp;
  final int externalPort;
  ReqNewP2PCtrlAsClient({
    this.intranetIp = '',
    this.intranetPort = 0,
    this.externalIp = '',
    this.externalPort = 0,
  });
  factory ReqNewP2PCtrlAsClient.fromMap(Map<String, dynamic> m) =>
      ReqNewP2PCtrlAsClient(
        intranetIp: m['IntranetIp'] ?? '',
        intranetPort: m['IntranetPort'] ?? 0,
        externalIp: m['ExternalIp'] ?? '',
        externalPort: m['ExternalPort'] ?? 0,
      );
}

class UDPAddr {
  final String ip;
  final int port;
  final String zone;
  UDPAddr({this.ip = '', this.port = 0, this.zone = ''});
  factory UDPAddr.fromMap(Map<String, dynamic> m) => UDPAddr(
        ip: m['IP']?.toString() ?? '',
        port: m['Port'] ?? 0,
        zone: m['Zone']?.toString() ?? '',
      );
  Map<String, dynamic> toMap() => {'IP': ip, 'Port': port, 'Zone': zone};
}

class OK {
  OK();
  factory OK.fromMap(Map<String, dynamic> _) => OK();
}

class GatewayLogin {
  final String token;
  final String os;
  final String arch;
  final String version;
  GatewayLogin({
    required this.token,
    required this.os,
    required this.arch,
    required this.version,
  });
  Map<String, dynamic> toMap() => {
        'Token': token,
        'Os': os,
        'Arch': arch,
        'Version': version,
      };
}

class GatewayWorkConn {
  final String runId;
  final String secret;
  final String version;
  GatewayWorkConn({
    required this.runId,
    required this.secret,
    required this.version,
  });
  Map<String, dynamic> toMap() => {
        'RunId': runId,
        'Secret': secret,
        'Version': version,
      };
}

// --- Service Discovery Models ---

class FindmDNS {
  final String service;
  final String domain;
  final int second;
  FindmDNS({required this.service, this.domain = 'local', this.second = 4});
  factory FindmDNS.fromMap(Map<String, dynamic> m) => FindmDNS(
        service: m['Service'] ?? '',
        domain: m['Domain'] ?? 'local',
        second: m['Second'] ?? 4,
      );
}

class MDNSResult {
  final String instance;
  final String service;
  final String domain;
  final String hostName;
  final int port;
  final List<String> text;
  final int ttl;
  final List<String> addrIPv4;
  final List<String> addrIPv6;

  MDNSResult({
    this.instance = '',
    this.service = '',
    this.domain = '',
    this.hostName = '',
    this.port = 0,
    this.text = const [],
    this.ttl = 0,
    this.addrIPv4 = const [],
    this.addrIPv6 = const [],
  });

  Map<String, dynamic> toMap() => {
        'Instance': instance,
        'Service': service,
        'Domain': domain,
        'HostName': hostName,
        'Port': port,
        'Text': text,
        'TTL': ttl,
        'AddrIPv4': addrIPv4,
        'AddrIPv6': addrIPv6,
      };
}

class ScanPort {
  final String host;
  final int startPort;
  final int endPort;
  ScanPort({required this.host, required this.startPort, required this.endPort});
  factory ScanPort.fromMap(Map<String, dynamic> m) => ScanPort(
        host: m['Host'] ?? '',
        startPort: m['StartPort'] ?? 0,
        endPort: m['EndPort'] ?? 0,
      );
}

class Ipv6ClientHandleTask {
  String runId;
  String ipv6AddrIp;
  int ipv6AddrPort;

  Ipv6ClientHandleTask({
    this.runId = '',
    this.ipv6AddrIp = '',
    this.ipv6AddrPort = 0,
  });

  factory Ipv6ClientHandleTask.fromMap(Map<String, dynamic> m) =>
      Ipv6ClientHandleTask(
        runId: m['RunId'] ?? '',
        ipv6AddrIp: m['Ipv6AddrIp'] ?? '',
        ipv6AddrPort: m['Ipv6AddrPort'] ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'RunId': runId,
        'Ipv6AddrIp': ipv6AddrIp,
        'Ipv6AddrPort': ipv6AddrPort,
      };
}

// --- Parse message from type string + JSON map ---

Object? parseMessage(String typeStr, Map<String, dynamic> data) {
  final localType = typeMap[typeStr] ?? typeStr;
  switch (localType) {
    case 'ConnectTCP':
      return ConnectTCP.fromMap(data);
    case 'ConnectSTCP':
      return ConnectSTCP.fromMap(data);
    case 'ConnectUDP':
      return ConnectUDP.fromMap(data);
    case 'ConnectWs':
      return ConnectWs.fromMap(data);
    case 'ConnectWss':
      return ConnectWss.fromMap(data);
    case 'ConnectSSH':
      return ConnectSSH.fromMap(data);
    case 'ConnectSerialPort':
      return ConnectSerialPort.fromMap(data);
    case 'NewService':
      return NewService.fromMap(data);
    case 'NewSubSession':
      return NewSubSession.fromMap(data);
    case 'RequestNewWorkConn':
      return RequestNewWorkConn.fromMap(data);
    case 'Ping':
      return Ping.fromMap(data);
    case 'CheckStatusRequest':
      return CheckStatusRequest.fromMap(data);
    case 'JsonResponse':
      return JsonResponse.fromMap(data);
    case 'DeleteGatewayJwt':
      return DeleteGatewayJwt.fromMap(data);
    case 'ReqNewP2PCtrlAsServer':
      return ReqNewP2PCtrlAsServer.fromMap(data);
    case 'ReqNewP2PCtrlAsClient':
      return ReqNewP2PCtrlAsClient.fromMap(data);
    case 'OK':
      return OK.fromMap(data);
    case 'UDPAddr':
      return UDPAddr.fromMap(data);
    default:
      return null;
  }
}
