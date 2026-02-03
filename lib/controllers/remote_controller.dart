import 'package:flutter/material.dart';
import '../network/remote_client.dart';
import '../network/input_client.dart';

class RemoteController extends ChangeNotifier {
  final RemoteClient client;
  final InputClient input = InputClient();

  String status = "Idle";
  String? _ip;

  RemoteController(this.client) {
    client.events.listen((e) {
      status = e.type.name;
      notifyListeners();
    });
  }

  Future<void> connect(String ip) async {
    _ip = ip;
    status = "Connecting";
    notifyListeners();
    await client.connect(ip);
    await input.connect(ip);
  }

  Future<void> pair(String pin) async {
    status = "Pairing";
    notifyListeners();
    await client.pair(pin, "flutter_device");
  }

  void move(int dx, int dy) => input.move(dx, dy);
  void click() => input.click();
}
