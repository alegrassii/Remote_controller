import 'package:flutter/material.dart';
import '../network/remote_client.dart';

/// Controller stile MVVM: la UI osserva questo stato.
class RemoteController extends ChangeNotifier {
  final RemoteClient client;

  String status = "Idle";

  RemoteController(this.client) {
    client.events.listen((e) {
      switch (e.type) {
        case RemoteEventType.connected:
          status = "Connected";
          break;
        case RemoteEventType.disconnected:
          status = "Disconnected";
          break;
        case RemoteEventType.paired:
          status = "Paired";
          break;
        case RemoteEventType.error:
          status = "Error: ${e.data}";
          break;
        default:
          break;
      }
      notifyListeners();
    });
  }

  Future<void> connect(String ip) async {
    status = "Connecting...";
    notifyListeners();
    await client.connect(ip);
  }

  Future<bool> pair(String pin) async {
    status = "Pairing...";
    notifyListeners();
    final ok = await client.pair(pin, "my_redmi");
    if (!ok) {
      status = "Pair failed";
      notifyListeners();
    }
    return ok;
  }

  void move(int dx, int dy) => client.move(dx, dy);
  void click() => client.click();
}
