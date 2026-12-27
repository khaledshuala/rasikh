import 'spoken.dart';

/// Roughly how many seconds [part] takes to say, measured with the natural voices.
double spokenSeconds(SpokenPart part) => part.text.length * (part.lang == 'ar' ? .085 : .075) + part.pause.inMilliseconds / 1000;

/// Seconds to wait before the first sentence so that no later one is missing when its turn comes.
///
/// [load] is the time the phone needs to make one second of speech; [made] tells which parts are ready;
/// [speed] is the pace of the player.
double headStart(List<SpokenPart> parts, bool Function(int i) made, {required double load, required double speed}) {
  var ready = 0.0, wanted = 0.0, wait = 0.0;
  for (final (i, part) in parts.indexed) {
    final seconds = spokenSeconds(part);
    // A little slower than measured, because phones slow down when they get warm.
    if (!made(i)) ready += seconds * load * 1.15;
    if (ready - wanted > wait) wait = ready - wanted;
    wanted += seconds / speed;
  }
  return wait;
}
