import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';

/// Eventi generati dal server o dallo stesso client.
enum RemoteEventType { connected, disconnected, paired, error, message }

class RemoteEvent {
  final RemoteEventType type;
  final dynamic data;
  RemoteEvent(this.type, [this.data]);
}

/// Classe principale che gestisce il socket, pairing, token e messaggi.
///
/// Architettura:
/// - un solo listener sul socket
/// - manager dei completer per richieste "bloccanti"
/// - token salvato in SharedPreferences
class RemoteClient {
  SecureSocket? _socket;
  String? _token;

  final _eventController = StreamController<RemoteEvent>.broadcast();
  Stream<RemoteEvent> get events => _eventController.stream;

  Completer<Map<String, dynamic>>? _pairCompleter;

  bool get isConnected => _socket != null;
  bool get isPaired => _token != null;

  /// Carica il token da memoria
  Future<void> loadToken() async {
    final sp = await SharedPreferences.getInstance();
    _token = sp.getString('device_token');
  }

  Future<void> _saveToken(String t) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString('device_token', t);
    _token = t;
  }

  /// Connetti TLS al server
  Future<void> connect(String ip) async {
    if (_socket != null) {
      await disconnect();
    }

    try {
      _socket = await SecureSocket.connect(
        ip,
        5000,
        timeout: const Duration(seconds: 5),
        onBadCertificate: (X509Certificate cert) {
          // In produzione fare certificate pinning!
          return true;
        },
      );

      _eventController.add(RemoteEvent(RemoteEventType.connected));

      // Unico listener
      _socket!.listen(
        _onData,
        onDone: () {
          _eventController.add(RemoteEvent(RemoteEventType.disconnected));
          _socket = null;
        },
        onError: (e) {
          _eventController.add(RemoteEvent(RemoteEventType.error, e));
          _socket = null;
        },
      );
    } catch (e) {
      _eventController.add(RemoteEvent(RemoteEventType.error, e));
      rethrow;
    }
  }

  /// Chiude la connessione
  Future<void> disconnect() async {
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
  }

  /// Parsing dei messaggi del server
  void _onData(List<int> data) {
    final text = utf8.decode(data);
    for (var line in text.split("\n")) {
      if (line.trim().isEmpty) continue;

      try {
        final msg = jsonDecode(line);

        // Risposta pairing?
        if (_pairCompleter != null &&
            !_pairCompleter!.isCompleted &&
            msg["status"] != null) {
          _pairCompleter!.complete(msg);
          _pairCompleter = null;
          return;
        }

        // Eventi generici (ack, logs…)
        _eventController.add(RemoteEvent(RemoteEventType.message, msg));
      } catch (_) {
        // ignora
      }
    }
  }

  /// Invia un JSON al server
  void sendJson(Map<String, dynamic> map) {
    if (_socket == null) return;
    final msg = jsonEncode(map) + "\n";
    _socket!.write(msg);
  }

  /// Pairing via PIN
  Future<bool> pair(String pin, String deviceName) async {
    if (_socket == null) throw "Not connected";

    _pairCompleter = Completer<Map<String, dynamic>>();

    sendJson({"cmd": "pair", "pin": pin, "name": deviceName});

    try {
      final resp =
          await _pairCompleter!.future.timeout(const Duration(seconds: 5));

      if (resp["status"] == "ok" && resp["token"] != null) {
        await _saveToken(resp["token"]);
        _eventController.add(RemoteEvent(RemoteEventType.paired));
        return true;
      } else {
        return false;
      }
    } catch (e) {
      _eventController.add(RemoteEvent(RemoteEventType.error, e));
      return false;
    }
  }

  /// Comandi remoti
  void move(int dx, int dy) {
    if (_token == null) return;
    sendJson({"token": _token, "cmd": "move", "dx": dx, "dy": dy});
  }

  void click() {
    if (_token == null) return;
    sendJson({"token": _token, "cmd": "click", "button": "left"});
  }

  void scroll(int amount) {
    if (_token == null) return;
    sendJson({"token": _token, "cmd": "scroll", "amount": amount});
  }

  void key(String key) {
    if (_token == null) return;
    sendJson({"token": _token, "cmd": "keypress", "key": key});
  }
}
