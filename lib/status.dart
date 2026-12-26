import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';

/// Clock, connection and battery, shown with the video controls while the system bar is hidden.
class PhoneStatus extends StatefulWidget {
  const PhoneStatus({super.key});
  @override
  State<PhoneStatus> createState() => _PhoneStatusState();
}

class _PhoneStatusState extends State<PhoneStatus> {
  int? battery;
  bool charging = false;
  String network = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _read();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => _read());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    try {
      final data = await native.invokeMapMethod<String, dynamic>('status');
      if (!mounted || data == null) return;
      setState(() {
        battery = data['battery'] as int?;
        charging = data['charging'] == true;
        network = '${data['network'] ?? ''}';
      });
    } on PlatformException catch (e) {
      debugPrint('status: ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = battery;
    final icon = switch (network) {
      'wifi' => Icons.wifi_rounded,
      'mobile' => Icons.signal_cellular_alt_rounded,
      'other' => Icons.public_rounded,
      'none' => Icons.wifi_off_rounded,
      _ => null,
    };
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Builder(builder: (context) {
          final now = TimeOfDay.now();
          final hour = now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod;
          final text = '$hour:${now.minute.toString().padLeft(2, '0')}';
          const style = TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500);
          final twelve = !MediaQuery.alwaysUse24HourFormatOf(context);
          return Row(mainAxisSize: MainAxisSize.min, children: [
            if (twelve) ...[
              Text(now.period == DayPeriod.am ? t('ص', 'AM') : t('م', 'PM'), style: style),
              const SizedBox(width: 4),
            ],
            Text(twelve ? text : '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                style: style),
          ]);
        }),
        if (icon != null) ...[
          const SizedBox(width: 8),
          Icon(icon, size: 15, color: network == 'none' ? Colors.white54 : Colors.white),
        ],
        if (level != null) ...[
          const SizedBox(width: 8),
          if (charging) const Icon(Icons.bolt_rounded, size: 14, color: Color(0xFF6BE585)),
          _Battery(level, charging),
        ],
      ]),
    );
  }
}

/// A small battery that empties like the real one, with the percentage inside.
class _Battery extends StatelessWidget {
  const _Battery(this.level, this.charging);
  final int level;
  final bool charging;

  @override
  Widget build(BuildContext context) {
    // Green only while plugged in; otherwise light, turning amber and red as it runs low.
    final color = charging
        ? const Color(0xFF2FA84F)
        : level <= 15
            ? const Color(0xFFE5484D)
            : level <= 30
                ? const Color(0xFFE0A21A)
                : Colors.white54;
    return Semantics(
      label: '$level%',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 33,
          height: 16,
          padding: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: Colors.white70, width: 1.2),
          ),
          child: Stack(fit: StackFit.expand, children: [
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: (level / 100).clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2.5)),
              ),
            ),
            Center(
              child: Text('$level',
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 2)],
                  )),
            ),
          ]),
        ),
        Container(
          width: 2,
          height: 6,
          decoration: const BoxDecoration(
            color: Colors.white70,
            borderRadius: BorderRadius.horizontal(right: Radius.circular(2)),
          ),
        ),
      ]),
    );
  }
}
