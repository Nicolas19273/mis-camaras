import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/device.dart';
import '../screens/camera_view_screen.dart';
import '../screens/group_view_screen.dart';
import '../services/app_store.dart';
import '../theme.dart';
import 'day_summary_screen.dart';
import 'photo_hd_screen.dart';
import 'plates_screen.dart';

// --- Entender lo que se dijo (funciones puras, con pruebas) --------------------

enum VoiceAction { openCamera, photo, summary, plates, group, live, devices, home, unknown }

class VoiceCommand {
  const VoiceCommand(this.action, [this.target]);

  final VoiceAction action;

  /// Nombre de la cámara o grupo (tal como se dijo).
  final String? target;

  @override
  String toString() => '$action(${target ?? ''})';
}

/// Minúsculas, sin tildes ni signos.
String normalizeSpeech(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñ';
  const to = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  final clean = b.toString().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // "cámara uno" y "cámara 1" son lo mismo.
  const numbers = {
    'uno': '1', 'una': '1', 'dos': '2', 'tres': '3', 'cuatro': '4', 'cinco': '5', 'seis': '6',
    'siete': '7', 'ocho': '8', 'nueve': '9', 'diez': '10', 'once': '11', 'doce': '12',
  };
  return clean.split(' ').map((w) => numbers[w] ?? w).join(' ');
}

const _filler = {
  'la', 'el', 'los', 'las', 'de', 'del', 'a', 'al', 'me', 'mi', 'por', 'favor', 'en', 'un', 'una',
  'camara', 'camaras', 'quiero', 'ver', 'muestra', 'muestrame', 'mostrar', 'abre', 'abrir', 'mira', 'mirar',
  'pon', 'ponme', 'ensename', 'oye', 'campro', 'vista', 'que', 'esta', 'pasando', 'hay',
};

String _strip(String s, Set<String> extra) =>
    s.split(' ').where((w) => w.isNotEmpty && !_filler.contains(w) && !extra.contains(w)).join(' ');

VoiceCommand parseVoice(String text) {
  final t = normalizeSpeech(text);
  if (t.isEmpty) return const VoiceCommand(VoiceAction.unknown);
  final words = t.split(' ').toSet();
  if (words.any((w) => w.startsWith('patente'))) return const VoiceCommand(VoiceAction.plates);
  if (words.contains('resumen') || t.contains('que paso') || words.any((w) => w.startsWith('movimiento'))) {
    final rest = _strip(t, {'resumen', 'dia', 'hoy', 'paso', 'movimiento', 'movimientos', 'ayer'});
    return VoiceCommand(VoiceAction.summary, rest.isEmpty ? null : rest);
  }
  if (words.contains('foto') || words.contains('fotografia') || words.contains('captura')) {
    final rest = _strip(t, {'foto', 'fotografia', 'captura', 'saca', 'sacar', 'toma', 'tomar', 'hd'});
    return VoiceCommand(VoiceAction.photo, rest.isEmpty ? null : rest);
  }
  if (words.contains('grupo')) {
    final rest = _strip(t, {'grupo'});
    return VoiceCommand(VoiceAction.group, rest.isEmpty ? null : rest);
  }
  if (words.contains('mosaico') || t == 'todas' || t.contains('todas las camaras') || t.contains('en vivo')) {
    return const VoiceCommand(VoiceAction.live);
  }
  if (words.contains('equipos')) return const VoiceCommand(VoiceAction.devices);
  if (words.contains('inicio')) return const VoiceCommand(VoiceAction.home);
  final rest = _strip(t, const {});
  return rest.isEmpty ? const VoiceCommand(VoiceAction.unknown) : VoiceCommand(VoiceAction.openCamera, rest);
}

int _lev(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i + 1;
    for (var j = 0; j < b.length; j++) {
      final cost = a[i] == b[j] ? 0 : 1;
      cur[j + 1] = min(min(cur[j] + 1, prev[j + 1] + 1), prev[j] + cost);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Qué tan parecido es lo dicho a un nombre (0 a 1).
double speechSimilarity(String said, String name) {
  final a = normalizeSpeech(said);
  final b = _strip(normalizeSpeech(name), const {});
  final bb = b.isEmpty ? normalizeSpeech(name) : b;
  if (a.isEmpty || bb.isEmpty) return 0;
  if (a == bb) return 1;
  if (bb.contains(a) || a.contains(bb)) return 0.9;
  final ta = a.split(' ').toSet();
  final tb = bb.split(' ').toSet();
  // Palabras que coinciden (o casi, por errores del reconocimiento).
  var hits = 0.0;
  for (final x in ta) {
    var best = 0.0;
    for (final y in tb) {
      final d = _lev(x, y);
      final s = 1 - d / max(x.length, y.length);
      if (s > best) best = s;
    }
    if (best >= 0.75) hits += best;
  }
  final overlap = hits / max(ta.length, tb.length);
  final whole = 1 - _lev(a, bb) / max(a.length, bb.length);
  return max(overlap, whole);
}

/// El nombre más parecido, si se parece lo suficiente.
int? bestMatch(String said, List<String> names, {double threshold = 0.55}) {
  int? best;
  var score = threshold;
  for (var i = 0; i < names.length; i++) {
    final s = speechSimilarity(said, names[i]);
    if (s > score || (s == score && best == null)) {
      score = s;
      best = i;
    }
  }
  return best;
}

// --- Escuchar y ejecutar ---------------------------------------------------------

/// Abre la hoja de "te escucho" y ejecuta lo que se diga.
Future<void> showVoiceCommand(
  BuildContext context,
  AppStore store, {
  ValueChanged<int>? onGoTo,
  void Function(List<CameraRef> cameras, int index)? onOpenCamera,
}) async {
  HapticFeedback.mediumImpact();
  final command = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _VoiceSheet(store: store),
  );
  if (command == null || !context.mounted) return;
  await runVoiceCommand(context, store, command, onGoTo: onGoTo, onOpenCamera: onOpenCamera);
}

Future<void> runVoiceCommand(
  BuildContext context,
  AppStore store,
  String said, {
  ValueChanged<int>? onGoTo,
  void Function(List<CameraRef> cameras, int index)? onOpenCamera,
}) async {
  final cmd = parseVoice(said);
  final nav = Navigator.of(context);
  final cams = store.cameras;
  void say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  int? cam(String? target) => target == null ? null : bestMatch(target, [for (final c in cams) c.label]);

  switch (cmd.action) {
    case VoiceAction.openCamera:
      final i = cam(cmd.target);
      if (i == null) return say('No encontré la cámara "${cmd.target}". Prueba con su nombre: "muéstrame la entrada".');
      if (onOpenCamera != null) {
        onOpenCamera(cams, i);
      } else {
        await nav.push(MaterialPageRoute<void>(builder: (_) => CameraViewScreen(cameras: cams, initialIndex: i, store: store)));
      }
    case VoiceAction.photo:
      final i = cam(cmd.target) ?? (cams.length == 1 ? 0 : null);
      if (i == null) return say('¿De qué cámara? Di por ejemplo "foto de la entrada".');
      await nav.push(MaterialPageRoute<void>(builder: (_) => PhotoHdScreen(store: store, camera: cams[i])));
    case VoiceAction.summary:
      final i = cam(cmd.target);
      await nav.push(MaterialPageRoute<void>(
        builder: (_) => DaySummaryScreen(store: store, initialCamera: i == null ? null : cams[i]),
      ));
    case VoiceAction.plates:
      await nav.push(MaterialPageRoute<void>(builder: (_) => PlatesScreen(store: store)));
    case VoiceAction.group:
      final groups = store.groups;
      final i = cmd.target == null ? null : bestMatch(cmd.target!, [for (final g in groups) g.name]);
      if (i == null) return say(groups.isEmpty ? 'Este cliente no tiene grupos.' : 'No encontré ese grupo.');
      await nav.push(MaterialPageRoute<void>(builder: (_) => GroupViewScreen(store: store, groupId: groups[i].id)));
    case VoiceAction.live:
      onGoTo?.call(0);
    case VoiceAction.devices:
      onGoTo?.call(1);
    case VoiceAction.home:
      onGoTo?.call(2);
    case VoiceAction.unknown:
      say('No te entendí. Prueba: "muéstrame la entrada" o "resumen del patio".');
  }
}

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet({required this.store});

  final AppStore store;

  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> with SingleTickerProviderStateMixin {
  static final _speech = SpeechToText();
  static bool _ready = false;
  static String? _locale;

  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  String _text = '';
  double _level = 0;
  bool _listening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _pulse.dispose();
    if (_speech.isListening) _speech.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _text = '';
    });
    try {
      if (!_ready) {
        _ready = await _speech.initialize(
          onError: (e) {
            if (mounted) setState(() => _error = 'No te escuché bien. Toca el micrófono e inténtalo de nuevo.');
          },
          onStatus: (s) {
            if (!mounted) return;
            setState(() => _listening = s == 'listening');
          },
        );
        if (_ready) {
          final locales = await _speech.locales();
          String? pick(bool Function(String) test) {
            for (final l in locales) {
              if (test(l.localeId.toLowerCase())) return l.localeId;
            }
            return null;
          }

          _locale = pick((id) => id.startsWith('es') && id.contains('cl')) ?? pick((id) => id.startsWith('es'));
        }
      }
      if (!_ready) {
        setState(() => _error = 'El reconocimiento de voz no está disponible. Revisa el permiso del micrófono.');
        return;
      }
      await _speech.listen(
        onResult: _onResult,
        localeId: _locale,
        listenFor: const Duration(seconds: 10),
        pauseFor: const Duration(seconds: 3),
        onSoundLevelChange: (l) {
          if (mounted) setState(() => _level = ((l + 2) / 12).clamp(0.0, 1.0));
        },
        listenOptions: SpeechListenOptions(partialResults: true, cancelOnError: true),
      );
      setState(() => _listening = true);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo usar el micrófono.');
    }
  }

  void _onResult(SpeechRecognitionResult r) {
    if (!mounted) return;
    setState(() => _text = r.recognizedWords);
    if (r.finalResult && r.recognizedWords.trim().isNotEmpty) {
      HapticFeedback.lightImpact();
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (mounted) Navigator.of(context).pop(r.recognizedWords);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const pink = Color(0xFFFF5C7A);
    final cams = widget.store.cameras;
    final examples = <String>[
      if (cams.isNotEmpty) 'Muéstrame ${cams.first.label.toLowerCase()}',
      if (cams.length > 1) 'Foto de ${cams[1].label.toLowerCase()}',
      'Resumen del día',
      'Patentes',
      'Mosaico',
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: _listening ? () => _speech.stop() : _start,
              child: SizedBox(
                width: 170,
                height: 170,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) {
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_listening)
                          for (final phase in [0.0, 0.33, 0.66])
                            Builder(builder: (context) {
                              final t = (_pulse.value + phase) % 1;
                              final s = 80 + 90 * t * (0.6 + 0.4 * _level);
                              return Container(
                                width: s,
                                height: s,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: pink.withValues(alpha: 0.18 * (1 - t)),
                                ),
                              );
                            }),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: 84 + 14 * _level,
                          height: 84 + 14 * _level,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [pink, pink.withValues(alpha: 0.6)]),
                            boxShadow: [BoxShadow(color: pink.withValues(alpha: 0.5), blurRadius: 24)],
                          ),
                          child: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded, color: Colors.white, size: 40),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Text(
                _error ?? (_text.isEmpty ? (_listening ? 'Te escucho…' : 'Toca el micrófono para hablar') : '"$_text"'),
                key: ValueKey(_error ?? _text.isEmpty),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _text.isEmpty ? 17 : 20,
                  fontWeight: FontWeight.w700,
                  color: _error != null ? AppColors.danger : AppColors.text,
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('PRUEBA DECIR', style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: AppColors.textMuted)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in examples)
                  ActionChip(
                    label: Text(e),
                    onPressed: () => Navigator.of(context).pop(e),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
