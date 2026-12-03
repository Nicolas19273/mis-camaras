import 'package:flutter/material.dart';

import '../theme.dart';

/// Pide un texto en un diálogo (renombrar, notas...). Devuelve el texto o null
/// si se cancela.
///
/// El campo de texto vive dentro del propio diálogo y se libera cuando el
/// diálogo termina de cerrarse. (Liberarlo apenas se cierra, mientras todavía
/// se ve la animación de salida, hacía fallar la app.)
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  int minLines = 1,
  int maxLines = 1,
  String confirmText = 'Guardar',
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _TextPromptDialog(
      title: title,
      label: label,
      initial: initial,
      hint: hint,
      minLines: minLines,
      maxLines: maxLines,
      confirmText: confirmText,
    ),
  );
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.hint,
    required this.minLines,
    required this.maxLines,
    required this.confirmText,
  });

  final String title;
  final String label;
  final String initial;
  final String? hint;
  final int minLines;
  final int maxLines;
  final String confirmText;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _accept() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    final singleLine = widget.maxLines == 1;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: singleLine ? TextInputAction.done : TextInputAction.newline,
        decoration: fieldDecoration(widget.label, hint: widget.hint),
        onSubmitted: singleLine ? (_) => _accept() : null,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(onPressed: _accept, child: Text(widget.confirmText)),
      ],
    );
  }
}
