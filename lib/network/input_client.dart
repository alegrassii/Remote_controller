import 'dart:io';
import 'dart:typed_data';

class InputClient {
  late RawDatagramSocket _sock;
  late InternetAddress _server;
  static const int port = 5001;

  Future<void> connect(String ip) async {
    _server = InternetAddress(ip);
    _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  }

  void move(int dx, int dy) {
    final b = ByteData(7);
    b.setUint8(0, 0x01);
    b.setInt16(1, dx, Endian.little);
    b.setInt16(3, dy, Endian.little);
    b.setUint8(5, 0);
    b.setUint8(6, 0);
    _sock.send(b.buffer.asUint8List(), _server, port);
  }

  void click() {
    _sock.send(Uint8List.fromList([0x02, 1]), _server, port);
  }
}
