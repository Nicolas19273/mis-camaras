import 'package:flutter/material.dart';

import '../models/device.dart';
import '../recording/recording.dart';
import '../recording/recording_monitor.dart';
import '../theme.dart';

/// Resumen de la grabación de un equipo, en palabras (para listas y fichas).
class RecSummary {
  const RecSummary(this.label, this.color, this.icon);

  final String label;
  final Color color;
  final IconData icon;

  /// Junta el estado de todas las cámaras del equipo en una sola frase.
  factory RecSummary.of(Device d) {
    final monitor = RecordingMonitor.instance;
    final states = [for (var ch = 1; ch <= d.channels; ch++) monitor.stateOf(d, ch)];
    final recording = states.where((s) => s == RecState.recording).length;
    if (states.contains(RecState.problem)) {
      return const RecSummary('Problema al grabar', AppColors.connecting, Icons.warning_amber_rounded);
    }
    if (recording > 0) {
      final label = d.isRecorder && recording < d.channels ? 'Grabando $recording de ${d.channels}' : 'Grabando';
      return RecSummary(label, AppColors.danger, Icons.fiber_manual_record);
    }
    if (states.contains(RecState.armed)) {
      return const RecSummary('Graba con movimiento', AppColors.live, Icons.radio_button_checked);
    }
    if (states.isNotEmpty && states.every((s) => s == RecState.off)) {
      return const RecSummary('Sin grabar', AppColors.textMuted, Icons.stop_circle_outlined);
    }
    return const RecSummary('Grabación sin revisar', AppColors.textMuted, Icons.help_outline);
  }
}

/// Etiqueta con el estado de grabación («● Grabando», «Sin grabar»…), que se
/// actualiza sola. Reemplaza al punto de color sin texto.
class RecStatusChip extends StatelessWidget {
  const RecStatusChip({super.key, required this.device, this.onTap, this.compact = false});

  final Device device;
  final VoidCallback? onTap;

  /// Versión chica para listas.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: RecordingMonitor.instance,
      builder: (context, _) {
        final s = RecSummary.of(device);
        return Material(
          color: s.color.withValues(alpha: 0.14),
          shape: StadiumBorder(side: BorderSide(color: s.color.withValues(alpha: 0.35))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: compact ? 4 : 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(s.icon, size: compact ? 12 : 14, color: s.color),
                  const SizedBox(width: 5),
                  Text(
                    s.label,
                    style: TextStyle(
                      color: s.color == AppColors.textMuted ? AppColors.text : s.color,
                      fontSize: compact ? 11.5 : 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
