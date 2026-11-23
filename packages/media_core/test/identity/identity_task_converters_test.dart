import 'package:flutter_test/flutter_test.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/identity_json_converters.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/operation/operation_context.dart';
import 'package:media_core/src/task/definition/task_context.dart';
import 'package:media_core/src/task/definition/task_state.dart';
import 'package:media_core/src/task/descriptor/task_id.dart';
import 'package:media_core/src/task/descriptor/task_json_converters.dart';
import 'package:media_core/src/task/descriptor/task_priority.dart';
import 'package:media_core/src/task/descriptor/task_type.dart';

/// The generated-JSON converter shims: each one is a two-line delegation to
/// the id's own `fromJson`/`toJson`, so the pins cover exactly that — the
/// round trip survives and a wrong payload shape is refused.
void main() {
  group('identity converters', () {
    test('every identity converter round-trips the string it wraps', () {
      final cases = <(JsonConverter<Object, String>, Object)>[
        (const PlayerIdJsonConverter(), PlayerId('p1')),
        (const SessionIdJsonConverter(), SessionId('s1')),
        (const SlotIdJsonConverter(), SlotId('slot-1')),
        (const SourceIdJsonConverter(), SourceId('src-1')),
        (const OperationIdJsonConverter(), OperationId('op-1')),
        (const RequestIdJsonConverter(), RequestId('req-1')),
        (const GenerationIdJsonConverter(), GenerationId('gen-1')),
      ];

      for (final (converter, id) in cases) {
        final value = id.toString();
        expect(converter.fromJson(value), id, reason: value);
        expect(converter.toJson(id), value, reason: value);
      }
    });

    test('a non-string payload is refused by every identity converter', () {
      final converters = <JsonConverter<Object, String>>[
        const PlayerIdJsonConverter(),
        const SessionIdJsonConverter(),
        const SlotIdJsonConverter(),
        const SourceIdJsonConverter(),
        const OperationIdJsonConverter(),
        const RequestIdJsonConverter(),
        const GenerationIdJsonConverter(),
      ];

      for (final converter in converters) {
        // The converter's static signature admits only String, and the
        // runtime honours it before the body ever runs: a dynamic call
        // with an int dies as a TypeError at the parameter check. The
        // FormatException guards live one layer down, in the id modules'
        // own suites.
        expect(
          () => (converter as dynamic).fromJson(7),
          throwsA(isA<TypeError>()),
          reason: converter.runtimeType.toString(),
        );
      }
    });
  });

  group('task converters', () {
    test('the task id round-trips and refuses an empty string', () {
      const converter = TaskIdJsonConverter();

      expect(converter.toJson(TaskId('t1')), 't1');
      expect(converter.fromJson('t1'), TaskId('t1'));
      expect(() => converter.fromJson('   '), throwsArgumentError);
    });

    test('the task type and state round-trip their string values', () {
      expect(const TaskTypeJsonConverter().toJson(TaskType('harvest')), 'harvest');
      expect(const TaskTypeJsonConverter().fromJson('harvest'), TaskType('harvest'));

      final state = TaskState('reconsidering');
      expect(const TaskStateJsonConverter().toJson(state), 'reconsidering');
      expect(const TaskStateJsonConverter().fromJson('reconsidering'), state);
    });

    test('the task priority rides its numeric level and refuses words', () {
      const converter = TaskPriorityJsonConverter();
      final priority = TaskPriority.fromJson(2);

      expect(converter.toJson(priority), 2);
      expect(converter.fromJson(2), priority);
      // The typed facade takes only int; the tolerant Object?-based
      // `TaskPriority.fromJson` (which accepts numeric strings) sits below
      // it and is pinned by the priority module's own suite.
      expect(() => (converter as dynamic).fromJson('urgent'), throwsA(isA<TypeError>()));
    });

    test('the task context survives its map round trip', () {
      const converter = TaskContextJsonConverter();
      const context = TaskContext(metadata: <String, Object?>{'tag': 'hd'}, description: 'the nightly harvest');

      final decoded = converter.fromJson(converter.toJson(context));

      expect(decoded, context);
      expect(decoded.metadata['tag'], 'hd');
    });

    test('the operation context keeps its typed ids through the map', () {
      const converter = OperationContextJsonConverter();
      final context = OperationContext(
        playerId: PlayerId('p1'),
        quality: '1080p',
        parameters: const <String, Object?>{'reason': 'test'},
      );

      final decoded = converter.fromJson(converter.toJson(context));

      expect(decoded.playerId, PlayerId('p1'));
      expect(decoded.quality, '1080p');
      expect(decoded.parameters['reason'], 'test');
    });
  });
}
