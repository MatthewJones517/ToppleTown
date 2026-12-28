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
  static const double rockTouchKnockoutDv = 0.5;

  /// Any new contact that delivers this much dv knocks a villager out: a
  /// block landing on it, a wall slamming into it, or the villager's own
  /// landing (3.0 m/s is a free fall of 0.46 m, half a villager).
  static const double impactKnockoutDv = 3.0;

  /// A block coming down on a villager's head or shoulders needs far less:
  /// this is the "structure collapsed on them" rule. For a stone slab it is
  /// a drop of about 6 cm, for a plank about 20 cm.
  static const double crushKnockoutDv = 0.9;

  /// How far above the capsule center a contact must be to count as "on
  /// the head".
  static const double crushContactHeight = 0.15;

  /// The villager's own velocity jumping by this much between two fixed
  /// steps. Catches hits through things already touching, where no new
  /// contact (and so no impulse report) ever arrives.
  static const double joltKnockoutDv = 3.2;

  /// Ended up [dropKnockoutHeight] below where it started and stayed slower
  /// than [dropKnockoutSpeed] for [dropKnockoutTime].
  static const double dropKnockoutHeight = 0.5;
  static const double dropKnockoutSpeed = 0.6;
  static const double dropKnockoutTime = 0.25;

  /// Lying over for [tippedKnockoutTime]: more than 60 degrees from
  /// upright, the angle [tippedKnockoutCos] is the cosine of.
  static const double tippedKnockoutCos = 0.5;
  static const double tippedKnockoutTime = 0.7;

  /// A knocked-out villager hops up at [knockoutHopSpeed] and tumbles for
  /// [knockoutBeat] seconds before it goes poof.
  static const double knockoutBeat = 0.55;
  static const double knockoutHopSpeed = 2.4;

  /// Glass breaks when one new contact carries this much impulse, or its
  /// velocity jumps this much in one step.
  static const double glassBreakImpulse = 0.8;
  static const double glassBreakJoltDv = 4.5;

  /// A rock that smashes glass keeps this share of the speed it had before.
  static const double rockThroughGlassKeep = 0.72;

  /// TNT goes off when one new contact carries this much impulse, or its
  /// velocity jumps this much in one step.
  static const double tntTriggerImpulse = 1.0;
  static const double tntTriggerJoltDv = 4.5;

  /// The blast pushes everything within [tntRadius] and knocks out every
  /// villager within [tntKnockoutRadius].
  static const double tntRadius = 3.6;
  static const double tntKnockoutRadius = 2.6;

  /// Impulse at the center of the blast (so a 1 kg body leaves at this
  /// speed); falls off linearly to nothing at [tntRadius], and lighter
  /// bodies are capped at [tntMaxDv].
  static const double tntImpulse = 5.0;
  static const double tntMaxDv = 8.0;

  /// A crate caught in another crate's blast goes off this much later.
  static const double tntChainFuse = 0.12;

  // -------------------------------------------------------- shot lifecycle

  /// A freshly loaded level is ready once it has stood still, but not
  /// before [settleInMinTime], and at [settleInMaxTime] whatever it is
  /// doing.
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
  static const double rockLinger = 0.5;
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

  /// The wait after a spent rock lasts at least [settleMinTime]. After the
  /// last rock it ends at [settleMaxTime] even with debris still moving,
  /// unless that debris is near a villager (see [settleLastMaxTime]).
  static const double settleMinTime = 0.6;
  static const double settleMaxTime = 7.0;

  /// How often the world is checked for rest.
  static const double settleCheckInterval = 0.1;

  /// With rocks left, the slingshot is handed back as soon as nothing
  /// within reach of a standing villager is moving, or after this long
  /// whatever is going on. Reach is [threatReach] along the ground (half
  /// the longest block, half a villager and a margin) plus what the mover
  /// covers in [threatLookahead] seconds.
  static const double settleReloadMaxTime = 5.0;
  static const double threatReach = 1.8;
  static const double threatLookahead = 0.75;

  /// After the last rock the level is not called lost at [settleMaxTime]
  /// while something within reach of a villager is still moving; this is
  /// the point where it is called anyway.
  static const double settleLastMaxTime = 12.0;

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

  /// The elevation is solved from the aim point and the pull (Sling.solve),
  /// so the floor has to let a full pull still pass through a target on the
  /// ground: from a pouch 2.9 m up, the flattest shot at the nearest
  /// structures (18 m) leaves 3 degrees below level. It was 4 degrees above
  /// when the player set the elevation by hand; at that floor every hard
  /// shot at a ground target would sail over it.
  static const double minPitchDeg = -8;
  static const double maxPitchDeg = 50;
  static const double maxYawDeg = 34;

  // Point and pull. A press puts the aim point under the pointer, a drag
  // down the screen from there draws the sling, a drag sideways slides the
  // aim point, and letting go fires.

  /// A full pull is this share of the view height when there is that much
  /// room under the press, and whatever room there is when there is not
  /// (see PullRule): full power is always inside the window. The last
  /// [pullEdgeFraction] above the bottom edge is not counted as room, and a
  /// full pull is never shorter than [pullMinFraction].
  static const double pullFullFraction = 0.25;
  static const double pullMinFraction = 0.02;
  static const double pullEdgeFraction = 0.01;

  /// The pointer has to move this share of the view height sideways before
  /// the aim point starts to slide with it, so the wobble of a hand pulling
  /// straight down does not drag the aim off what was pressed.
  static const double slideDeadFraction = 0.03;

  /// A press only moves the aim point to places the sling can shoot at: at
  /// least this far downrange, and no farther past the level's focus
  /// sphere than [aimFarMargin] (ground beyond that reads as the air above
  /// the structure, which is what is under the pointer on screen).
  static const double aimMinRange = 6;
  static const double aimFarMargin = 6;

  /// A press this close to a standing villager (meters off its body, about
  /// a dozen pixels) counts as a press on it.
  static const double aimVillagerSnap = 0.25;

  /// Keys move the aim point this fast, and one notch of the wheel raises
  /// it this far.
  static const double aimNudgeSpeed = 3.2;
  static const double aimWheelStep = 0.5;

  /// How high above the tallest thing in the level the aim point may go.
  static const double aimHeadroomAbove = 6;

  /// Width of the aim marker as a share of the view height.
  static const double reticleScreenFraction = 0.062;

  /// The preview arc runs all the way to the aim point (or to the ground
  /// when the rock falls short), in this many points, and never longer
  /// than this.
  static const int previewPoints = 33;
  static const double previewMaxSeconds = 4.5;

  // ---------------------------------------------------------------- camera
  //
  // Screen positions below are shares of the frame from its middle: 0 is
  // the center, +1 the top (or right) edge, -1 the bottom (or left) edge.
  // The HUD sits in the four corners, the goal counter at the top center
  // (above 0.78) and the first-shot hint at the bottom center (below
  // -0.78); the menu's title covers the top middle and its Play button the
  // bottom middle.

  /// The lens before any level is loaded.
  static const double cameraFovDeg = 34;

  /// Never lower than this above the ground, never farther out sideways
  /// than this (the fences stand at 16.2 with bushes and trees on them).
  static const double cameraMinHeight = 1.2;
  static const double cameraMaxX = 13.0;

  // Aiming view. The eye stands behind and to the left of the slingshot
  // (the sunlit side), so the slingshot sits low and right of center and
  // the trajectory dots run up and across to the target instead of piling
  // up on top of it.

  /// How far behind the pouch's rest the eye stands, and how far to its
  /// right (negative is left). At 11.5 m the fork is as wide in the frame
  /// as it was from 6 m through the old wide lens, and the structure is
  /// half as large again.
  static const double aimBack = 11.5;
  static const double aimSide = -1.7;

  /// The eye is raised from [aimMinRise] above the pouch until the fork's
  /// tips sit [aimForkGapDeg] below the foot of everything in the level, so
  /// the slingshot is never drawn over a target; never above
  /// [aimMaxHeight].
  static const double aimMinRise = 0.9;
  static const double aimMaxHeight = 7.5;
  static const double aimForkGapDeg = 1.0;

  /// The lens is fitted with the pouch drawn this far sitting at
  /// -[aimBottomAnchor] and the top of the structure plus [aimHeadroom]
  /// meters at +[aimTopAnchor]. Deeper or steeper pulls tilt the view down
  /// to keep the pouch above -[aimPouchFloor], until the top of the
  /// structure is at +[aimTopHold], just under the goal counter; from
  /// there the pouch sinks instead, as far as -[aimPouchEdge]. A structure
  /// too tall for the widest lens may reach up to +[aimTopLimit].
  static const double aimFitPull = 0.75;
  static const double aimBottomAnchor = 0.76;
  static const double aimTopAnchor = 0.68;
  static const double aimTopLimit = 0.86;
  static const double aimHeadroom = 0.7;
  static const double aimPouchFloor = 0.84;
  static const double aimTopHold = 0.72;
  static const double aimPouchEdge = 0.95;

  /// The lens is never longer or wider than this, and always wide enough
  /// for the level's focus sphere to span no more than [aimSphereFill] of
  /// the frame's width.
  static const double aimFovMinDeg = 22;
  static const double aimFovMaxDeg = 40;
  static const double aimSphereFill = 0.92;

  /// Where the level's focus sits across the frame: a little left of
  /// center, to balance the slingshot on the right.
  static const double aimFocusScreenX = -0.05;

  /// At full pull the eye has eased this far back and up: the stretch is
  /// felt in the camera as well as in the bands.
  static const double aimPullBack = 1.2;
  static const double aimPullRise = 0.2;

  /// The view turns with the aim by this share of the angle between the
  /// aim and the level's focus, once the pull has reached
  /// [aimYawPullFull], but never so far that the focus is more than
  /// [aimYawKeepFocus] of the way to the frame's edge. It is a small share
  /// (it was 0.7 when a drag had no tie to what was under the pointer): the
  /// player now presses on the thing to hit, and a view that swings far
  /// would slide that thing out from under the pointer during the pull.
  static const double aimYawFollow = 0.25;
  static const double aimYawPullFull = 0.2;
  static const double aimYawKeepFocus = 0.55;

  /// The move from the stand-off view back behind the slingshot.
  static const double aimReturnSeconds = 1.0;

  // Flight. The camera travels from the aiming spot to the stand-off spot
  // as the rock covers the ground to its target, so it arrives with it.

  /// Extra height in the middle of the move, how far the view leans toward
  /// the rock in mid-air, and how much the lens opens up mid-flight (the
  /// widening is what sells the speed).
  static const double followLift = 0.8;
  static const double followLookAtRock = 0.45;
  static const double followFovKick = 7;

  // Stand-off view: frames what the shot set in motion, from the
  // slingshot's side of it.

  static const double holdFovDeg = 34;

  /// Swung this far to one side and raised this far, so the face the rock
  /// hit, the top of the structure and the ground it falls on all show.
  static const double holdSwingDeg = 27;
  static const double holdElevationDeg = 15;

  /// The framed box, with [holdPad] meters around it, fills up to these
  /// shares of the frame.
  static const double holdFillWidth = 0.80;
  static const double holdFillHeight = 0.74;
  static const double holdPad = 0.6;
  static const double holdMinDistance = 7.5;
  static const double holdMaxDistance = 44;

  /// The box is never smaller than this (half sizes in meters; the width
  /// also never under this share of the level's focus radius), so a single
  /// tumbling block does not get an extreme close-up.
  static const double holdMinHalfWidth = 2.3;
  static const double holdMinRadiusShare = 0.3;
  static const double holdMinHalfHeight = 1.7;

  /// Debris counts toward the box until it is this share of the focus
  /// radius outside the level as built; a block that skids farther is left
  /// to leave the frame.
  static const double holdArenaGrow = 0.6;

  /// A shot that lands within this of the line from the slingshot to the
  /// focus is watched from the left; farther right, from the right.
  static const double holdSideDeadband = 1.0;

  /// Something has to have moved this far from where it stood when the
  /// rock left to count as part of the action.
  static const double actionMoveDistance = 0.15;

  /// The slow-motion beat closes in on the last villager: a box of these
  /// half sizes around it, through a slightly longer lens.
  static const double spotlightHalfWidth = 2.4;
  static const double spotlightHalfHeight = 1.8;
  static const double spotlightFovDeg = 30;

  // After a win: a slow sweep across the front of the structure.

  static const double celebrateFovDeg = 36;
  static const double celebrateElevationDeg = 17;
  static const double celebrateSweepDeg = 50;
  static const double celebrateRate = 0.24;

  // Intro: an establishing shot from the front, low in the frame under the
  // level's name card, then a pull back to the slingshot.

  static const double introSeconds = 3.6;

  /// A retry skips the establishing shot.
  static const double introRetrySeconds = 1.3;
  static const double introRetryBack = 5;
  static const double introRetryRise = 2.2;

  /// Share of the intro spent on the establishing shot.
  static const double introShowcaseShare = 0.56;
  static const double introFovDeg = 44;
  static const double introElevationDeg = 8;

  /// The camera drifts across the front between these angles from the line
  /// to the slingshot (negative is the sunlit left).
  static const double introSwingFromDeg = -17;
  static const double introSwingToDeg = -3;

  /// The band of the frame the stage is fitted into: under the name card,
  /// which ends at -0.27. A stage too tall to fit from [introMaxDistance]
  /// away gets a wider lens, up to [introFovMaxDeg].
  static const double introBandTop = -0.30;
  static const double introBandBottom = -0.94;
  static const double introMaxDistance = 44;
  static const double introFovMaxDeg = 58;
  static const double introLift = 1.0;

  // Menu: behind and to the left of the slingshot, drifting. The slingshot
  // stands in the lower right, the structure in the clear band between the
  // title and the Play button.

  static const double menuBack = 10.0;
  static const double menuSide = -4.6;
  static const double menuSway = 0.45;
  static const double menuHeight = 3.3;

  /// Where the middle of the structure sits across the frame, the band it
  /// is fitted into from top to bottom (the title's ribbon ends at +0.08,
  /// the Play button starts at -0.59), and the share of the frame's width
  /// the focus sphere is given. A structure too tall for the widest lens
  /// stays centered on the band and runs over both ends of it.
  static const double menuScreenX = -0.04;
  static const double menuBandTop = 0.03;
  static const double menuBandBottom = -0.55;
  static const double menuSphereFill = 0.6;
  static const double menuFovMinDeg = 26;
  static const double menuFovMaxDeg = 40;

  /// Largest turn of the camera from shake, in radians at the old 48
  /// degree lens (it is scaled with the lens so a hit moves the picture by
  /// the same share of the frame through any of them).
  static const double shakeTurn = 0.022;

  static const double slowMoScale = 0.3;
  static const double slowMoMaxRealSeconds = 2.6;
}
