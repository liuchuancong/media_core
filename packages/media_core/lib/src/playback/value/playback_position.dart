import 'package:equatable/equatable.dart';
import 'package:media_core/src/util/time/time_utils.dart';

/// Playback position value object.
///
/// Represents current playback timestamp.
///
/// Does not:
///
/// - perform seeking
/// - control player backend
/// - update playback state
final class PlaybackPosition extends Equatable {
  /// Creates the media time the engine reports having reached.
  const PlaybackPosition({required this.value});

  /// Reads a position written by [toMap].
  ///
  /// A missing `milliseconds` becomes the very start of the media, the same
  /// value [isZero] reports before anything has played.
  factory PlaybackPosition.fromMap(Map<String, dynamic> map) {
    return PlaybackPosition.fromMilliseconds(map['milliseconds'] as int? ?? 0);
  }

  /// Creates zero position.
  const PlaybackPosition.zero() : value = Duration.zero;

  /// Creates from milliseconds.
  factory PlaybackPosition.fromMilliseconds(int milliseconds) {
    return PlaybackPosition(value: Duration(milliseconds: milliseconds));
  }

  /// Current timestamp.
  final Duration value;

  /// Milliseconds.
  int get milliseconds => value.inMilliseconds;

  /// Seconds.
  double get seconds => TimeUtils.toSeconds(value);

  /// Whether position is zero.
  bool get isZero => value == Duration.zero;

  /// Whether position is valid.
  bool get isValid => milliseconds >= 0;

  /// Adds offset.
  ///
  /// A negative offset lands here instead of on `-`, and the same
  /// floor that `-` applies keeps the position from slipping below the
  /// start of the media: a position is never negative.
  PlaybackPosition operator +(Duration offset) {
    final result = value + offset;

    return PlaybackPosition(value: result < Duration.zero ? Duration.zero : result);
  }

  /// Subtracts offset.
  PlaybackPosition operator -(Duration offset) {
    final result = value - offset;

    return PlaybackPosition(value: result < Duration.zero ? Duration.zero : result);
  }

  /// Compare.
  bool operator <(PlaybackPosition other) {
    return value < other.value;
  }

  /// Whether this position is later than [other].
  bool operator >(PlaybackPosition other) {
    return value > other.value;
  }

  /// The `fromMap()` form: position as whole milliseconds, so any sub-millisecond
  /// remainder is dropped.
  Map<String, dynamic> toMap() {
    return {'milliseconds': milliseconds};
  }

  @override
  List<Object?> get props => [value];

  @override
  String toString() {
    return 'PlaybackPosition('
        '${value.inMilliseconds}ms)';
  }
}
