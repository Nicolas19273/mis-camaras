import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Un cliente (o lugar): sus equipos, cámaras y grupos van juntos y separados
/// de los de los demás clientes. Puede tener un PIN para abrirlo.
class ClientProfile {
  const ClientProfile({
    required this.id,
    required this.name,
    this.address,
    this.phone,
    this.contact,
    this.notes,
    this.colorIndex = 0,
    this.pinHash,
    this.pinSalt,
    this.createdAt,
    this.lastOpenedAt,
  });

  final String id;
  final String name;
  final String? address;
  final String? phone;

  /// Persona de contacto (dueño, encargado...).
  final String? contact;
  final String? notes;
  final int colorIndex;

  /// El PIN nunca se guarda: solo su huella (SHA-256 con sal).
  final String? pinHash;
  final String? pinSalt;
  final DateTime? createdAt;
  final DateTime? lastOpenedAt;

  bool get hasPin => pinHash != null && pinSalt != null;

  /// Iniciales para el avatar: "Juan Pérez" → "JP", "Ferretería" → "FE".
  String get initials {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) {
      final w = words.first;
      return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
    }
    return (words[0][0] + words[1][0]).toUpperCase();
  }

  bool checkPin(String pin) => hasPin && hashPin(pinSalt!, pin) == pinHash;

  /// Pone (o quita, con null) el PIN.
  ClientProfile withPin(String? pin) {
    if (pin == null || pin.isEmpty) {
      return ClientProfile(
        id: id,
        name: name,
        address: address,
        phone: phone,
        contact: contact,
        notes: notes,
        colorIndex: colorIndex,
        createdAt: createdAt,
        lastOpenedAt: lastOpenedAt,
      );
    }
    final salt = base64Url.encode(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    return copyWith(pinSalt: salt, pinHash: hashPin(salt, pin));
  }

  ClientProfile copyWith({
    String? name,
    String? address,
    String? phone,
    String? contact,
    String? notes,
    int? colorIndex,
    String? pinHash,
    String? pinSalt,
    DateTime? lastOpenedAt,
  }) =>
      ClientProfile(
        id: id,
        name: name ?? this.name,
        address: address ?? this.address,
        phone: phone ?? this.phone,
        contact: contact ?? this.contact,
        notes: notes ?? this.notes,
        colorIndex: colorIndex ?? this.colorIndex,
        pinHash: pinHash ?? this.pinHash,
        pinSalt: pinSalt ?? this.pinSalt,
        createdAt: createdAt,
        lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (address != null && address!.isNotEmpty) 'address': address,
        if (phone != null && phone!.isNotEmpty) 'phone': phone,
        if (contact != null && contact!.isNotEmpty) 'contact': contact,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        'color': colorIndex,
        if (pinHash != null) 'pinHash': pinHash,
        if (pinSalt != null) 'pinSalt': pinSalt,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
        if (lastOpenedAt != null) 'lastOpenedAt': lastOpenedAt!.toIso8601String(),
      };

  factory ClientProfile.fromJson(Map<String, dynamic> j) => ClientProfile(
        id: j['id'] as String,
        name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Cliente',
        address: j['address'] as String?,
        phone: j['phone'] as String?,
        contact: j['contact'] as String?,
        notes: j['notes'] as String?,
        colorIndex: j['color'] as int? ?? 0,
        pinHash: j['pinHash'] as String?,
        pinSalt: j['pinSalt'] as String?,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
        lastOpenedAt: DateTime.tryParse(j['lastOpenedAt'] as String? ?? ''),
      );
}

String hashPin(String salt, String pin) => sha256.convert(utf8.encode('$salt:$pin')).toString();
