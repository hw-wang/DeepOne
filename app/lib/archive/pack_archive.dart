/// Strict ZIP/JSON/PNG archive validation shared by theme packs and Workshop.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as image;

import 'pack_name_alias.dart';
import 'pack_rules.g.dart';

export 'pack_rules.g.dart';

part 'pack_zip.dart';
part 'pack_json.dart';
part 'pack_png.dart';

class PackValidationException implements Exception {
  const PackValidationException(this.code, [this.path]);
  final String code;
  final String? path;

  @override
  String toString() => 'PackValidationException($code${path == null ? '' : ': $path'})';
}

void _require(bool condition, String code, [String? path]) {
  if (!condition) throw PackValidationException(code, path);
}
