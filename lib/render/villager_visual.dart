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
  /// [clockStartSeconds] is where this villager's animation clock starts;
  /// giving each villager a different start keeps them from moving in step.
  StylizedVillager({
    required Node? model,
    required Material fallbackMaterial,
    required double clockStartSeconds,
  }) {
    Node rig;
    if (model != null) {
      rig = model;
      _head = model.getChildByName('head');
      _faces[VillagerFace.idle] = model.getChildByName('face_idle');
      _faces[VillagerFace.scared] = model.getChildByName('face_scared');
      _faces[VillagerFace.knockedOut] = model.getChildByName('face_ko');
      for (final entry in _faces.entries) {
        if (entry.value == null) {
          debugPrint(
            '[render] WARNING: villager "${model.name}" has no face node for ${entry.key.name}',
          );
        }
      }
      if (_head == null) {
        debugPrint(
          '[render] WARNING: villager "${model.name}" has no "head" node; it will not bob',
        );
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
    _headRestTransform = _head?.localTransform.clone();
    node.add(rig);
    rig.addComponent(_VillagerLife(this, clockStartSeconds));
    setFace(VillagerFace.idle);
  }

  @override
  final Node node = Node(name: 'villager');

  late final Node _rig;
  Node? _head;
  vm.Matrix4? _headRestTransform;
  final Map<VillagerFace, Node?> _faces = {};
  VillagerFace _face = VillagerFace.idle;

  VillagerFace get face => _face;

  @override
  void setFace(VillagerFace face) {
    _face = face;
    // Exactly one face shows. If the wanted one is missing, fall back to any
    // face the model does have rather than showing none.
    var faceToShow = _faces[face];
    faceToShow ??= _faces.values.firstWhere(
      (node) => node != null,
      orElse: () => null,
    );
    for (final candidate in _faces.values) {
      candidate?.visible = identical(candidate, faceToShow);
    }
  }

  // Soles are this far below the origin; the body sways about them.
  static const double _solesBelowOrigin = villagerHeight / 2;

  // Poses the body and the head for [seconds] on this villager's clock.
  //
  // Every motion is a sine wave, written as sin(seconds * speed) * reach:
  // the body's and head's turns in radians, the bob and the shiver in
  // meters.
  void _animate(double seconds) {
    double bodyLean, bodyTwist, bodyShiver = 0;
    double headBob, headNod, headGlance, headTilt;
    switch (_face) {
      case VillagerFace.idle:
        bodyLean = math.sin(seconds * 1.7) * 0.035;
        bodyTwist = math.sin(seconds * 0.9 + 1.3) * 0.05;
        headBob = math.sin(seconds * 3.4) * 0.008;
        headNod = math.sin(seconds * 1.7 + 0.6) * 0.05;
        // Every so often, a look to one side and back: only while a slow
        // wave is in the top fifth of its swing, which is stretched to run
        // from 0 to 1 (or to -1 on the other side).
        final wave = math.sin(seconds * 0.55);
        final look = wave.abs() > 0.8
            ? wave.sign * (wave.abs() - 0.8) * 5
            : 0.0;
        headGlance = look * 0.38;
        headTilt = math.sin(seconds * 1.1) * 0.04;
      case VillagerFace.scared:
        // Trembling.
        bodyLean = math.sin(seconds * 31.0) * 0.012;
        bodyTwist = 0;
        headBob = math.sin(seconds * 27.0).abs() * 0.01;
        headNod = -0.16;
        headGlance = math.sin(seconds * 6.0) * 0.12;
        headTilt = math.sin(seconds * 23.0) * 0.02;
        bodyShiver = math.sin(seconds * 37.0) * 0.008;
      case VillagerFace.knockedOut:
        // Slumped, the head tilted over and swaying a little.
        bodyLean = 0.1;
        bodyTwist = 0;
        headBob = 0;
        headNod = 0.22;
        headGlance = 0;
        headTilt = 0.3 + math.sin(seconds * 2.0) * 0.03;
    }
    // Body: lean about the soles, twist about the spine.
    _rig.localTransform =
        vm.Matrix4.translationValues(bodyShiver, -_solesBelowOrigin, 0)
          ..rotateZ(bodyLean)
          ..rotateY(bodyTwist)
          ..translateByDouble(0, _solesBelowOrigin, 0, 1);
    final head = _head;
    if (head != null) {
      head.localTransform = _headRestTransform!.clone()
        ..translateByDouble(0, headBob, 0, 1)
        ..rotateY(headGlance)
        ..rotateX(headNod)
        ..rotateZ(headTilt);
    }
  }
}

// Advances the idle animation on the scene's clock.
class _VillagerLife extends Component {
  _VillagerLife(this.villager, this._clockSeconds);

  final StylizedVillager villager;
  double _clockSeconds;

  @override
  void update(double deltaSeconds) {
    _clockSeconds += deltaSeconds;
    villager._animate(_clockSeconds);
  }
}
