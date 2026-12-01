import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/profile.dart';
import '../services/app_store.dart';
import '../theme.dart';

/// Colores para distinguir a los clientes de un vistazo.
const profileColors = <Color>[
  Color(0xFF2EE59D), // verde
  Color(0xFF4C9AFF), // azul
  Color(0xFFFFB020), // ámbar
  Color(0xFF9B8CFF), // violeta
  Color(0xFFFF5C7A), // rosado
  Color(0xFF22D3EE), // celeste
  Color(0xFFF2994A), // naranjo
  Color(0xFFA3E635), // lima
];

Color profileColor(ClientProfile p) => profileColors[p.colorIndex.abs() % profileColors.length];

/// Círculo con las iniciales del cliente, en su color.
class ClientAvatar extends StatelessWidget {
  const ClientAvatar({super.key, required this.profile, this.size = 44});

  final ClientProfile profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = profileColor(profile);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        profile.initials,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.36,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

/// Título de las barras de arriba dentro de un cliente: su avatar y nombre,
/// con una línea de estado debajo. Tocarlo vuelve a la lista de clientes.
class ClientAppBarTitle extends StatelessWidget {
  const ClientAppBarTitle({super.key, required this.store, required this.subtitle});

  final AppStore store;
  final Widget subtitle;

  @override
  Widget build(BuildContext context) {
    final profile = store.activeProfile;
    if (profile == null) return const SizedBox.shrink();
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).popUntil((r) => r.isFirst),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            ClientAvatar(profile: profile, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    child: subtitle,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "hoy", "ayer", "hace 3 días"...
String relativeDay(DateTime? when) {
  if (when == null) return 'nunca';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(when.year, when.month, when.day);
  final days = today.difference(day).inDays;
  if (days <= 0) return 'hoy';
  if (days == 1) return 'ayer';
  if (days < 7) return 'hace $days días';
  if (days < 30) {
    final w = days ~/ 7;
    return w == 1 ? 'hace 1 semana' : 'hace $w semanas';
  }
  final d = when.day.toString().padLeft(2, '0');
  final m = when.month.toString().padLeft(2, '0');
  return 'el $d/$m/${when.year}';
}

String plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';

const _channel = MethodChannel('mis_camaras/red');

/// Abre el marcador, el mapa o el navegador. Devuelve false si no se pudo.
Future<bool> openUri(String uri) async {
  try {
    return await _channel.invokeMethod<bool>('openUri', {'uri': uri}) ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> callPhone(BuildContext context, String phone) async {
  final clean = phone.replaceAll(RegExp(r'[^0-9+*#]'), '');
  if (!await openUri('tel:$clean') && context.mounted) {
    await Clipboard.setData(ClipboardData(text: phone));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No se pudo abrir el teléfono. Número copiado.')),
    );
  }
}

Future<void> openMap(BuildContext context, String address) async {
  final q = Uri.encodeComponent(address);
  if (await openUri('geo:0,0?q=$q')) return;
  if (await openUri('https://www.google.com/maps/search/?api=1&query=$q')) return;
  await Clipboard.setData(ClipboardData(text: address));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('No se pudo abrir el mapa. Dirección copiada.')),
  );
}
