import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'controllers/remote_controller.dart';
import 'network/remote_client.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final client = RemoteClient();
  await client.loadToken();

  runApp(
    ChangeNotifierProvider(
      create: (_) => RemoteController(client),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: RemotePage());
  }
}

class RemotePage extends StatelessWidget {
  final ipCtrl = TextEditingController(text: "192.168.1.100");
  final pinCtrl = TextEditingController();

  const RemotePage({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<RemoteController>();

    return Scaffold(
      appBar: AppBar(title: const Text("Remote Professional")),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Text("Status: ${ctrl.status}"),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: ipCtrl,
                    decoration: const InputDecoration(labelText: "Server IP"),
                  ),
                ),
                ElevatedButton(
                  onPressed: () => ctrl.connect(ipCtrl.text.trim()),
                  child: const Text("Connect"),
                ),
              ],
            ),

            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: pinCtrl,
                    decoration: const InputDecoration(labelText: "Pair PIN"),
                  ),
                ),
                ElevatedButton(
                  onPressed: () => ctrl.pair(pinCtrl.text.trim()),
                  child: const Text("Pair"),
                ),
              ],
            ),

            const SizedBox(height: 20),

            Expanded(
              child: Touchpad(
                onMove: ctrl.move,
                onClick: ctrl.click,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/* ---------- TOUCHPAD FIXATO ---------- */

class Touchpad extends StatefulWidget {
  final Function(int dx, int dy) onMove;
  final VoidCallback onClick;

  const Touchpad({super.key, required this.onMove, required this.onClick});

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  double _accumDx = 0;
  double _accumDy = 0;
  double _totalMove = 0;

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (_accumDx != 0 || _accumDy != 0) {
        widget.onMove(_accumDx.round(), _accumDy.round());
        _accumDx = 0;
        _accumDy = 0;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerMove: (e) {
        _accumDx += e.delta.dx;
        _accumDy += e.delta.dy;
        _totalMove += e.delta.distance;
      },
      onPointerUp: (_) {
        if (_totalMove < 5) widget.onClick(); // TAP vero
        _totalMove = 0;
      },
      child: Container(
        color: Colors.grey[300],
        child: const Center(child: Text("Touchpad Area")),
      ),
    );
  }
}
