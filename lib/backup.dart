import 'dart:convert';
import 'dart:typed_data';
import 'db.dart';

/// ملف النسخة الاحتياطية (نفس صيغة «استيراد نسخة احتياطية»).
Uint8List buildBackup() {
  final data = {
    'maps': [
      for (final m in DB.allMaps)
        {...m, if (m['img'] != null) 'img': base64Encode(m['img'] as Uint8List)}
    ],
    'pois': DB.allPois,
    'colors': {
      for (final k in DB.settings.keys)
        if ('$k'.startsWith('c_')) '$k'.substring(2): DB.colorOf('$k'.substring(2))
    },
    'props': [
      for (final p in DB.allProps)
        {
          ...p,
          'photos': [
            for (final x in (p['photos'] as List? ?? []).cast<Uint8List>())
              base64Encode(x)
          ]
        }
    ],
  };
  return Uint8List.fromList(utf8.encode(jsonEncode(data)));
}

String backupName() =>
    'alnajem_backup_${DateTime.now().toString().substring(0, 10)}.json';
