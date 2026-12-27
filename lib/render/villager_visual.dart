import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/catalog.dart';
import '../game/contract/visuals.dart';

/// A little person: the kit model under a root the game owns, with one of
/// three faces showing and a small idle life of its own (breathing sway, a
/// bobbing, glancing head; trembling when scared; slumped when knocked out).
///
/// Only descendants of [node] are ever moved.
class StylizedVillager implements VillagerVisual {
  StylizedVillager({required Node? model, required Material fallbackMaterial, required double phase}) {
    Node rig;
    if (model != null) {
      rig = model;
      _head = model.getChildByName('head');
      _faces[VillagerFace.idle] = model.getChildByName('face_idle');
      _faces[VillagerFace.scared] = model.getChildByName('face_scared');
      _faces[VillagerFace.ko] = model.getChildByName('face_ko');
      for (final entry in _faces.entries) {
        if (entry.value == null) {
          debugPrint('[render] WARNING: villager "${model.name}" has no face node for ${entry.key.name}');
        }
      }
      if (_head == null) {
        debugPrint('[render] WARNING: villager "${model.name}" has no "head" node; it will not bob');
      }
    } else {
      // Stand-in: a capsule the size of the physics shape.
      rig = Node(
        name: 'villager_stand_in',
        mesh: Mesh(
          CapsuleGeometry(
            radius: villagerRadius,
            height: villagerHeight,
            radialSegments: 16,
            capRings: 6,
          ),
          fallbackMaterial,
        ),
      );
    }
    _rig = rig;
    _headBase = _head?.localTransform.clone();
    node.add(rig);
    rig.addComponent(_VillagerLife(this, phase));
    setFace(VillagerFace.idle);
  }

  @override
  final Node node = Node(name: 'villager');

  late final Node _rig;
  Node? _head;
  vm.Matrix4? _headBase;
  final Map<VillagerFace, Node?> _faces = {};
  VillagerFace _face = VillagerFace.idle;

  VillagerFace get face => _face;

  @override
  void setFace(VillagerFace face) {
    _face = face;
    // Exactly one face shows. If the wanted one is missing, fall back to any
    // face the model does have rather than showing none.
    var shown = _faces[face];
    shown ??= _faces.values.firstWhere((n) => n != null, orElse: () => null);
    for (final candidate in _faces.values) {
      candidate?.visible = identical(candidate, shown);
    }
  }

  // Soles are this far below the origin; the body sways about them.
  static const double _soles = villagerHeight / 2;

  void _animate(double t) {
    double lean, twist, bob, nod, glance, tilt, shiverX = 0;
    switch (_face) {
      case VillagerFace.idle:
        lean = math.sin(t * 1.7) * 0.035;
        twist = math.sin(t * 0.9 + 1.3) * 0.05;
        bob = math.sin(t * 3.4) * 0.008;
        nod = math.sin(t * 1.7 + 0.6) * 0.05;
        // Every so often, a look to one side and back.
        final g = math.sin(t * 0.55);
        glance = (g.abs() > 0.8 ? g.sign * (g.abs() - 0.8) * 5 : 0.0) * 0.38;
        tilt = math.sin(t * 1.1) * 0.04;
      case VillagerFace.scared:
        lean = math.sin(t * 31.0) * 0.012;
        twist = 0;
        bob = math.sin(t * 27.0).abs() * 0.01;
        nod = -0.16;
        glance = math.sin(t * 6.0) * 0.12;
        tilt = math.sin(t * 23.0) * 0.02;
        shiverX = math.sin(t * 37.0) * 0.008;
      case VillagerFace.ko:
        lean = 0.1;
        twist = 0;
        bob = 0;
        nod = 0.22;
        glance = 0;
        tilt = 0.3 + math.sin(t * 2.0) * 0.03;
    }
    // Body: lean about the soles, twist about the spine.
    _rig.localTransform = vm.Matrix4.translationValues(shiverX, -_soles, 0)
      ..rotateZ(lean)
      ..rotateY(twist)
      ..translateByDouble(0, _soles, 0, 1);
    final head = _head;
    if (head != null) {
      head.localTransform = _headBase!.clone()
        ..translateByDouble(0, bob, 0, 1)
        ..rotateY(glance)
        ..rotateX(nod)
        ..rotateZ(tilt);
    }
  }
}

// Advances the idle animation on the scene's clock.
class _VillagerLife extends Component {
  _VillagerLife(this.villager, this._time);

  final StylizedVillager villager;
  double _time;

  @override
  void update(double deltaSeconds) {
    _time += deltaSeconds;
    villager._animate(_time);
  }
}
