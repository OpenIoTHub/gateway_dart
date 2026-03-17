const String version = '0.1.0';
const String commit = '';
const String date = '';
const String builtBy = 'dart';

String buildVersion(String ver, String com, String dat, String built) {
  String coalesce(String input, String fallback) =>
      input.isNotEmpty ? input : fallback;
  var result = coalesce(ver, version);
  result += '\ncommit: ${coalesce(com, commit)}';
  result += '\nbuilt at: ${coalesce(dat, date)}';
  result += '\nbuilt by: ${coalesce(built, builtBy)}';
  return result;
}

void printLogo() {
  print('');
  print(
      " ,-----.                       ,--.      ,--------.,--.  ,--.        ,--.   ");
  print(
      "'  .-.  ' ,---.  ,---. ,--,--, |  | ,---.'--.  .--'|  '--'  |,--.,--.|  |-.  ");
  print(
      "|  | |  || .-. || .-. :|      \\|  || .-. |  |  |   |  .--.  ||  ||  || .-. '");
  print(
      "'  '-'  '| '-' '\\   --.|  ||  ||  |' '-' '  |  |   |  |  |  |'  ''  '| `-' |");
  print(
      " `-----' |  |-'  `----'`--''--'`--' `---'   `--'   `--'  `--' `----'  `---'  ");
  print(
      "         `--'               gateway_dart  https://github.com/OpenIoTHub/gateway-go");
  print('');
}
