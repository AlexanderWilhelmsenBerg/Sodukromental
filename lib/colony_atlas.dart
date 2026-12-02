import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

const _assetFolder = 'assets/colony/buildings/';

Map<String, dynamic> _object(Object? value) =>
    (value as Map<dynamic, dynamic>).cast<String, dynamic>();

ui.Offset _point(Object? value) {
  final pair = value as List<dynamic>;
  return ui.Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble());
}

ui.Rect _rect(Object? value) {
  final items = (value as List<dynamic>).cast<num>();
  return ui.Rect.fromLTWH(
    items[0].toDouble(),
    items[1].toDouble(),
    items[2].toDouble(),
    items[3].toDouble(),
  );
}

enum BuildingStage { foundation, frame, complete }

class ColonyAtlas {
  ColonyAtlas._(this._core, this._civic, this._variants, this.props);

  final Map<String, ColonyBuilding> _core;
  final Map<String, ColonyBuilding> _civic;
  final Map<String, List<String>> _variants;
  final Map<String, ColonyWorkProp> props;
  static Future<ColonyAtlas>? _shared;

  static Future<ColonyAtlas> load() => _shared ??= _load();

  static Future<ColonyAtlas> _load() async {
    final core = await _manifest('buildings');
    final civic = await _manifest('civic');
    final work = await _manifest('work');
    final images = await Future.wait([
      _image(core['image'] as String),
      _image(civic['image'] as String),
      _image(work['image'] as String),
    ]);
    return ColonyAtlas._(
      _object(core['sprites']).map(
        (id, value) =>
            MapEntry(id, ColonyBuilding._(id, _object(value), images[0])),
      ),
      _object(civic['sprites']).map(
        (id, value) =>
            MapEntry(id, ColonyBuilding._(id, _object(value), images[1])),
      ),
      _object(core['variants']).map(
        (id, value) => MapEntry(id, (value as List<dynamic>).cast<String>()),
      ),
      _object(work['sprites']).map(
        (id, value) =>
            MapEntry(id, ColonyWorkProp._(id, _object(value), images[2])),
      ),
    );
  }

  static Future<Map<String, dynamic>> _manifest(String name) async => _object(
    jsonDecode(await rootBundle.loadString('$_assetFolder$name.json')),
  );

  static Future<ui.Image> _image(String name) async {
    final buffer = await ui.ImmutableBuffer.fromAsset('$_assetFolder$name');
    final codec = await ui.instantiateImageCodecFromBuffer(buffer);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  ColonyBuilding? building(String id, int variation) {
    final variants = _variants[id];
    if (variants != null && variants.isNotEmpty) {
      return _core[variants[variation % variants.length]];
    }
    return _civic.values.where((sprite) => sprite.buildingId == id).firstOrNull;
  }

  ColonyBuilding artFor(ColonyBuilding building, BuildingStage stage) {
    if (building.frames.containsKey(stage)) return building;
    return _core[building.constructionFrom] ?? building;
  }
}

class ColonyBuilding {
  ColonyBuilding._(this.id, Map<String, dynamic> json, this.image)
    : buildingId = json['buildingId'] as String,
      label = json['label'] as String,
      foot = _point(json['foot']),
      access = _point(json['access']),
      door = json['door'] == null ? null : _point(json['door']),
      footprint = _rect(json['footprint']),
      cover = _rect(json['cover']),
      jobs = _object(
        json['jobs'] ?? {},
      ).map((name, value) => MapEntry(name, _point(value))),
      attachments = _object(
        json['attachments'] ?? {},
      ).map((name, value) => MapEntry(name, _point(value))),
      sockets = _object(json['sockets']).map(
        (name, value) =>
            MapEntry(name, (value as List<dynamic>).map(_point).toList()),
      ),
      frames = _object(json['frames']).map(
        (name, value) =>
            MapEntry(BuildingStage.values.byName(name), _rect(value)),
      ),
      constructionFrom = (json['constructionFrom'] as String?)?.split('#').last;

  final String id, buildingId, label;
  final ui.Image image;
  final ui.Offset foot, access;
  final ui.Offset? door;
  final ui.Rect footprint, cover;
  final Map<String, ui.Offset> jobs, attachments;
  final Map<String, List<ui.Offset>> sockets;
  final Map<BuildingStage, ui.Rect> frames;
  final String? constructionFrom;
}

class ColonyWorkProp {
  ColonyWorkProp._(this.id, Map<String, dynamic> json, this.image)
    : origin = _point(json['origin']),
      attachment = _object(json['placement'])['attachment'] as String?,
      frames = (json['frames'] as List<dynamic>).map(_rect).toList(),
      clips = _object(json['clips']);

  final String id;
  final ui.Image image;
  final ui.Offset origin;
  final String? attachment;
  final List<ui.Rect> frames;
  final Map<String, dynamic> clips;

  ui.Rect? source(String clip, int elapsed, bool still) {
    final raw = clips[clip];
    if (raw == null) return null;
    final item = _object(raw);
    final indices = (item['frames'] as List<dynamic>).cast<int>();
    if (still) return frames[item['reducedMotionFrame'] as int];
    final durations = (item['durationMs'] as List<dynamic>).cast<int>();
    final total = durations.fold(0, (a, b) => a + b);
    var time = item['loop'] == true && total > 0 ? elapsed % total : elapsed;
    for (var i = 0; i < durations.length; i++) {
      if (time < durations[i]) return frames[indices[i]];
      time -= durations[i];
    }
    return frames[indices.last];
  }
}
