import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/profile.dart';
import '../theme.dart';
import '../widgets/ui_kit.dart';
import '../widgets/art.dart';
import '../widgets/client_ui.dart';

enum PinMode {
  /// Pide el PIN del cliente; devuelve true si es correcto.
  unlock,

  /// Pide un PIN nuevo dos veces; devuelve el PIN.
  create,
}

/// Teclado de PIN a pantalla completa (4 a 6 dígitos).
class PinScreen extends StatefulWidget {
  const PinScreen({super.key, required this.profile, required this.mode, this.reason});

  final ClientProfile profile;
  final PinMode mode;

  /// Texto debajo del título (por ejemplo "para borrar el cliente").
  final String? reason;

  @override
  State<PinScreen> createState() => _PinScreenState();
}

/// Intentos fallidos por cliente (se recuerdan mientras la app esté abierta).
final _failures = <String, int>{};
final _lockedUntil = <String, DateTime>{};

class _PinScreenState extends State<PinScreen> with SingleTickerProviderStateMixin {
  static const _minLen = 4;
  static const _maxLen = 6;
  static const _maxFailures = 5;

  String _pin = '';
  String? _first; // al crear: el primer ingreso
  String? _error;
  Timer? _ticker;
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  String get _id => widget.profile.id;

  Duration get _lockLeft {
    final until = _lockedUntil[_id];
    if (until == null) return Duration.zero;
    final left = until.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void initState() {
    super.initState();
    if (_lockLeft > Duration.zero) _startTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _shake.dispose();
    super.dispose();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_lockLeft == Duration.zero) {
        t.cancel();
        _failures[_id] = 0;
        _error = null;
      }
      setState(() {});
    });
  }

  void _tap(String digit) {
    if (_lockLeft > Duration.zero || _pin.length >= _maxLen) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (widget.mode == PinMode.unlock) {
      // Si ya es el correcto, entra sin tener que apretar ✓.
      if (_pin.length >= _minLen && widget.profile.checkPin(_pin)) {
        _success();
      } else if (_pin.length == _maxLen) {
        _submit();
      }
    }
  }

  void _back() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _success() {
    _failures[_id] = 0;
    Navigator.of(context).pop(true);
  }

  void _wrong(String message) {
    HapticFeedback.heavyImpact();
    _shake.forward(from: 0);
    setState(() {
      _pin = '';
      _error = message;
    });
  }

  void _submit() {
    if (_lockLeft > Duration.zero) return;
    if (_pin.length < _minLen) {
      _wrong('El PIN tiene al menos $_minLen dígitos');
      return;
    }
    switch (widget.mode) {
      case PinMode.unlock:
        if (widget.profile.checkPin(_pin)) {
          _success();
          return;
        }
        final n = (_failures[_id] ?? 0) + 1;
        _failures[_id] = n;
        if (n >= _maxFailures) {
          _lockedUntil[_id] = DateTime.now().add(const Duration(seconds: 30));
          _startTicker();
          _wrong('Demasiados intentos');
        } else {
          final left = _maxFailures - n;
          _wrong('PIN incorrecto · ${plural(left, 'intento', 'intentos')} más');
        }
      case PinMode.create:
        if (_first == null) {
          setState(() {
            _first = _pin;
            _pin = '';
          });
        } else if (_first == _pin) {
          Navigator.of(context).pop(_pin);
        } else {
          _first = null;
          _wrong('No coinciden. Escríbelo de nuevo.');
        }
    }
  }

  Future<void> _forgot() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('¿Olvidaste el PIN?'),
        content: const Text(
          'Por seguridad el PIN no se guarda en el teléfono, así que no se puede recuperar.\n\n'
          'Si no lo recuerdas, puedes borrar este cliente desde la lista (mantén apretada su tarjeta) '
          'y volver a agregar sus equipos con "Buscar cámaras". Las cámaras y el NVR no se tocan.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final locked = _lockLeft > Duration.zero;
    final title = switch (widget.mode) {
      PinMode.unlock => 'Ingresa el PIN',
      PinMode.create => _first == null ? 'Crea un PIN' : 'Repite el PIN',
    };
    final hint = locked
        ? 'Espera ${_lockLeft.inSeconds + 1} s para intentar de nuevo'
        : _error ??
            widget.reason ??
            (widget.mode == PinMode.create
                ? (_first == null ? 'De 4 a 6 números. Se pedirá al abrir este cliente.' : 'Para confirmar')
                : 'Este cliente está protegido');
    final hintColor = locked || _error != null ? AppColors.danger : AppColors.textMuted;
    final dots = max(_minLen, widget.mode == PinMode.create ? max(_pin.length, _minLen) : _minLen);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            const Spacer(),
            FadeSlideIn(
              child: GlowHalo(
                color: locked || _error != null ? AppColors.danger : accent,
                size: 124,
                child: ClientAvatar(profile: widget.profile, size: 64),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.profile.name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: AppColors.textMuted),
            ),
            const SizedBox(height: 18),
            Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 22),
            AnimatedBuilder(
              animation: _shake,
              builder: (context, child) => Transform.translate(
                offset: Offset(sin(_shake.value * pi * 6) * 12 * (1 - _shake.value), 0),
                child: child,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < max(dots, _pin.length); i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _pin.length ? accent : Colors.transparent,
                        border: Border.all(
                          color: i < _pin.length ? accent : AppColors.textMuted,
                          width: 2,
                        ),
                        boxShadow: i < _pin.length ? [BoxShadow(color: accent.withValues(alpha: 0.6), blurRadius: 10)] : null,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                hint,
                textAlign: TextAlign.center,
                style: TextStyle(color: hintColor, fontSize: 13.5),
              ),
            ),
            const Spacer(),
            _Keypad(
              enabled: !locked,
              canSubmit: _pin.length >= _minLen,
              onDigit: _tap,
              onBack: _back,
              onSubmit: _submit,
            ),
            const SizedBox(height: 8),
            if (widget.mode == PinMode.unlock)
              TextButton(onPressed: _forgot, child: const Text('¿Olvidaste el PIN?'))
            else
              const SizedBox(height: 48),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({
    required this.enabled,
    required this.canSubmit,
    required this.onDigit,
    required this.onBack,
    required this.onSubmit,
  });

  final bool enabled;
  final bool canSubmit;
  final ValueChanged<String> onDigit;
  final VoidCallback onBack;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    // Teclas más chicas en pantallas bajas, para que todo quepa.
    final size = MediaQuery.sizeOf(context).height < 720 ? 62.0 : 74.0;

    Widget key({String? digit, IconData? icon, VoidCallback? onTap, Color? color}) {
      return Padding(
        padding: const EdgeInsets.all(7),
        child: Material(
          color: digit != null ? AppColors.surface : Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: digit != null
                    ? Text(
                        digit,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w500,
                          color: enabled ? AppColors.text : AppColors.textMuted,
                        ),
                      )
                    : Icon(icon, size: 28, color: color ?? AppColors.text),
              ),
            ),
          ),
        ),
      );
    }

    Widget row(List<String> digits) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [for (final d in digits) key(digit: d, onTap: () => onDigit(d))],
        );

    return Column(
      children: [
        row(['1', '2', '3']),
        row(['4', '5', '6']),
        row(['7', '8', '9']),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            key(icon: Icons.backspace_outlined, onTap: onBack, color: AppColors.textMuted),
            key(digit: '0', onTap: () => onDigit('0')),
            key(
              icon: Icons.check_circle,
              onTap: onSubmit,
              color: canSubmit && enabled ? accent : AppColors.border,
            ),
          ],
        ),
      ],
    );
  }
}
