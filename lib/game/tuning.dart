/// Every number that shapes how the game feels, in one place.
///
/// Units are meters, seconds, kilograms and N*s. "dv" values are velocity
/// changes in m/s (an impulse divided by the mass of the body that took it),
/// which keeps thresholds independent of how heavy a thing is.
library;

import 'package:flutter_scene/physics.dart';

import 'contract/catalog.dart';

abstract final class Tuning {
  // ---------------------------------------------------------------- physics

  /// 120 Hz. Tall stacks of mixed-density blocks creep at 60 Hz; at 120 Hz
  /// they stand dead still and go to sleep, and it is still cheap (150
  /// bodies cost well under a millisecond per step).
  static const double fixedTimestep = 1 / 120;

  /// Enough catch-up steps for a 15 fps frame; longer hitches drop time.
  static const int maxSubsteps = 8;

  static const double gravity = 9.81;

  /// Rapier's default internal substeps per step (not settable through the
  /// engine). Only the trajectory preview needs to know.
  static const int solverSubsteps = 4;

  /// Wood is light, glass in the middle, stone heavy, and the spread is
  /// kept near 2 to 1 so a stone slab on wooden posts does not make the
  /// solver jitter. Only the ratios matter; wood is 1 for easy sums (a post
  /// is 0.26 kg, a long plank 0.29 kg, a stone block 0.95 kg).
  static const PhysicsMaterial wood = PhysicsMaterial(
    density: 1.0,
    friction: 0.8,
    restitution: 0.04,
  );
  static const PhysicsMaterial stone = PhysicsMaterial(
    density: 2.2,
    friction: 0.9,
    restitution: 0.02,
  );
  static const PhysicsMaterial glass = PhysicsMaterial(
    density: 1.4,
    friction: 0.5,
    restitution: 0.04,
  );
  static const PhysicsMaterial tnt = PhysicsMaterial(
    density: 1.0,
    friction: 0.8,
    restitution: 0.04,
  );

  /// Ground and cliff tops: grippy and dead, so debris stops instead of
  /// skating away.
  static const PhysicsMaterial ground = PhysicsMaterial(
    friction: 1.0,
    restitution: 0.0,
  );

  /// The densest thing in the game, yet at 0.28 kg it weighs only about as
  /// much as one wooden post and a third of a stone block. That is what
  /// makes collapses read as weight rather than as an explosion: a centered
  /// hit sends a post off at about half the rock's speed (not 20 m across
  /// the field), the rock spends most of its momentum on the first thing it
  /// meets, and stone has to be toppled with a high hit instead of swept
  /// away.
  static const PhysicsMaterial rock = PhysicsMaterial(
    density: 3.0,
    friction: 0.7,
    restitution: 0.1,
  );

  static PhysicsMaterial blockMaterial(BlockMaterial material) =>
      switch (material) {
        BlockMaterial.wood => wood,
        BlockMaterial.stone => stone,
        BlockMaterial.glass => glass,
        BlockMaterial.tnt => tnt,
      };

  /// Light damping: enough to stop endless rolling and help piles go quiet,
  /// not enough to make falling look like it happens in syrup.
  static const double blockLinearDamping = 0.05;
  static const double blockAngularDamping = 0.35;
  static const double rockLinearDamping = 0.0;
  static const double rockAngularDamping = 0.6;

  // ------------------------------------------------------------- villagers

  /// A villager is the catalog capsule plus a small flat foot at the soles.
  /// A bare capsule balances on its round end like an egg and never stands
  /// still; with the foot a villager rests flat, sleeps, and behaves like a
  /// bowling pin: it shrugs off a nudge and goes over for good once tilted
  /// past about 20 degrees.
  static const PhysicsMaterial villagerShell = PhysicsMaterial(
    density: 0.5,
    friction: 0.9,
    restitution: 0.1,
  );
  static const PhysicsMaterial villagerFoot = PhysicsMaterial(
    density: 6,
    friction: 0.9,
    restitution: 0.0,
  );

  /// Half extents of the foot box; its bottom face is level with the soles.
  static const double villagerFootHalfWidth = 0.15;
  static const double villagerFootHalfHeight = 0.04;
  static const double villagerLinearDamping = 0.1;
  static const double villagerAngularDamping = 0.6;

  // ---------------------------------------------------------------- damage

  /// A rock that touches a villager knocks it out when the touch carries at
  /// least this much dv (so a spent rock rolling up to a toe does nothing).
  static const double rockTouchKoDv = 0.5;

  /// Any new contact that delivers this much dv knocks a villager out: a
  /// block landing on it, a wall slamming into it, or the villager's own
  /// landing (3.0 m/s is a free fall of 0.46 m, half a villager).
  static const double impactKoDv = 3.0;

  /// A block coming down on a villager's head or shoulders needs far less:
  /// this is the "structure collapsed on them" rule. For a stone slab it is
  /// a drop of about 6 cm, for a plank about 20 cm.
  static const double crushKoDv = 0.9;

  /// How far above the capsule center a contact must be to count as "on
  /// the head".
  static const double crushContactHeight = 0.15;

  /// The villager's own velocity jumping by this much between two fixed
  /// steps. Catches hits through things already touching, where no new
  /// contact (and so no impulse report) ever arrives.
  static const double joltKoDv = 3.2;

  /// Ended up this far below where it started and nearly stopped.
  static const double dropKoHeight = 0.5;
  static const double dropKoSpeed = 0.6;
  static const double dropKoTime = 0.25;

  /// Lying over (more than 60 degrees from upright) for this long.
  static const double tippedKoCos = 0.5;
  static const double tippedKoTime = 0.7;

  /// Knocked out, still tumbling, about to go poof.
  static const double koBeat = 0.55;
  static const double koHopSpeed = 2.4;

  /// Glass breaks when one new contact carries this much impulse, or its
  /// velocity jumps this much in one step.
  static const double glassBreakImpulse = 0.8;
  static const double glassBreakJoltDv = 4.5;

  /// A rock that smashes glass keeps this share of the speed it had before.
  static const double rockThroughGlassKeep = 0.72;

  static const double tntTriggerImpulse = 1.0;
  static const double tntTriggerJoltDv = 4.5;
  static const double tntRadius = 3.6;
  static const double tntKoRadius = 2.6;

  /// Impulse at the center of the blast (so a 1 kg body leaves at this
  /// speed); falls off linearly to nothing at [tntRadius], and lighter
  /// bodies are capped at [tntMaxDv].
  static const double tntImpulse = 5.0;
  static const double tntMaxDv = 8.0;
  static const double tntChainFuse = 0.12;

  // -------------------------------------------------------- shot lifecycle

  /// Longest a level may take to stand still after loading.
  static const double settleInMinTime = 0.4;
  static const double settleInMaxTime = 5.0;

  /// The flight ends when the rock has hit something and stayed slower than
  /// this for [flightSlowTime], when it has been this long since the first
  /// hit, when it leaves the field, or at the cap.
  static const double flightSlowSpeed = 1.5;
  static const double flightSlowTime = 0.3;
  static const double flightAfterHitMax = 3.0;
  static const double flightMaxTime = 9.0;

  /// A spent rock lingers this long, then goes as soon as it is nearly
  /// still (it never vanishes mid-bounce), or after [rockLingerMax] more.
  static const double rockLinger = 0.9;
  static const double rockLingerMax = 2.5;

  /// Once the rock has been in contact for [rockBrakeDelay] it is braked,
  /// so a miss does not roll across the meadow for five seconds while the
  /// player waits. The first instants after impact are left alone so the
  /// rock still ploughs through what it hits. The brake is almost all on
  /// the spin (rolling resistance: a rolling ball loses speed at 2/7 of the
  /// angular damping, here 4 per second); linear damping stays low because
  /// it also slows falling, and a rock knocked off a cliff must not float.
  static const double rockBrakeDelay = 0.3;
  static const double rockBrakeLinearDamping = 0.5;
  static const double rockBrakeAngularDamping = 14.0;

  /// Rest means nothing awake is faster than this for [settleQuietTime].
  static const double restLinearSpeed = 0.18;
  static const double restAngularSpeed = 0.45;
  static const double settleQuietTime = 0.5;
  static const double settleMinTime = 0.6;
  static const double settleMaxTime = 7.0;
  static const double settleCheckInterval = 0.1;

  /// Anything outside this box is out of play: villagers are knocked out,
  /// blocks and rocks are removed so they cannot stall the settle.
  static const double boundsX = 20;
  static const double boundsZNear = 9;
  static const double boundsZFar = -48;
  static const double boundsYLow = -1.5;

  // ------------------------------------------------------------- slingshot

  /// Where the pouch rests when there is no visual to ask (headless runs).
  /// Matches the art kit's slingshot (assets/models/manifest.json).
  static const double slingRestX = 0;
  static const double slingRestY = 2.92;
  static const double slingRestZ = 0.32;

  /// Launch speed is linear in the pull: [launchSpeedMin] at no pull,
  /// [launchSpeedMax] at full pull. Measured with the headless runner at
  /// the default 20 degree elevation: a ground target at 18 m takes a pull
  /// of 0.28, at 26 m 0.46, at 34 m 0.61 (0.62 in the far corner), and a
  /// villager 5 m up on a platform at 26 m takes 0.71. The one spot that
  /// needs the elevation raised is the top of a structure on the farthest
  /// platform (34 m away, 8 m up): 0.70 at 30 degrees. Nothing in the zone
  /// needs a full pull.
  static const double launchSpeedMin = 9;
  static const double launchSpeedMax = 30;

  /// How far the pouch travels from rest at full pull.
  static const double maxStretch = 2.3;

  /// Releasing with less pull than this cancels the shot.
  static const double cancelPull = 0.12;

  static const double defaultPitchDeg = 20;
  static const double minPitchDeg = 4;
  static const double maxPitchDeg = 50;
  static const double maxYawDeg = 34;

  /// Share of the view height the pointer travels for a full pull, and share
  /// of the view width for the full yaw range to one side.
  static const double pullScreenFraction = 0.40;
  static const double yawScreenFraction = 0.42;

  /// The preview shows this much of the flight.
  static const double previewSeconds = 0.62;
  static const int previewPoints = 14;

  // ---------------------------------------------------------------- camera

  static const double cameraFovDeg = 48;
  static const double introSeconds = 2.8;
  static const double slowMoScale = 0.3;
  static const double slowMoMaxRealSeconds = 2.6;
}
