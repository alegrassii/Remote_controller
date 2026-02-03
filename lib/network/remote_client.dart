import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';

enum RemoteEventType { connected, disconnected, paired, error }

class RemoteEvent {
  final RemoteEventType type;
  final dynamic data;
  RemoteEvent(this.type, [this.data]);
}

class RemoteClient {
  SecureSocket? _socket;
  String? _token;

  final _events = StreamController<RemoteEvent>.broadcast();
  Stream<RemoteEvent> get events => _events.stream;

  Completer<Map<String, dynamic>>? _pairCompleter;

  Future<void> loadToken() async {
    final sp = await SharedPreferences.getInstance();
    _token = sp.getString("device_token");
  }

  Future<void> _saveToken(String t) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString("device_token", t);
    _token = t;
  }

  Future<void> connect(String ip) async {
    _socket = await SecureSocket.connect(
      ip,
      5000,
      onBadCertificate: (_) => true,
    );

    _events.add(RemoteEvent(RemoteEventType.connected));

    _socket!.listen((data) {
      final msg = jsonDecode(utf8.decode(data));
      if (_pairCompleter != null && !_pairCompleter!.isCompleted) {
        _pairCompleter!.complete(msg);
        _pairCompleter = null;
      }
    });
  }

  Future<bool> pair(String pin, String name) async {
    _pairCompleter = Completer();
    _socket!.write(jsonEncode({
      "cmd": "pair",
      "pin": pin,
      "name": name,
    }) + "\n");

    final resp = await _pairCompleter!.future;
    if (resp["status"] == "ok") {
      await _saveToken(resp["token"]);
      _events.add(RemoteEvent(RemoteEventType.paired));
      return true;
    }
    return false;
  }
}
