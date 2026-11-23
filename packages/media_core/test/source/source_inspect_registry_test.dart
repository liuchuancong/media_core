import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/core/model/player_info.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/source/library.dart';
import 'package:media_core/src/source/descriptor/source_headers.dart';
import 'package:media_core/src/source/inspect/source_inspect_context.dart';
import 'package:media_core/src/source/inspect/source_inspector.dart';
import 'package:media_core/src/source/inspect/source_validator.dart';
import 'package:media_core/src/source/resolve/source_resolve_context.dart';
import 'package:media_core/src/source/resolve/source_resolver.dart';
import 'package:media_core/src/source/service/source_registry.dart';

/// The source layer's residual seams: the inspection context, the input
/// validator, and the registry that wires resolvers and inspectors into a
/// service. The chains and the service itself are covered by the existing
/// audit suite and are not repeated here.
void main() {
  group('SourceInspectContext', () {
    test('the empty context answers no request, headers or metadata', () {
      const context = SourceInspectContext.empty;

      expect(context.hasRequestId, isFalse);
      expect(context.hasHeaders, isFalse);
      expect(context.hasMetadata, isFalse);
    });

    test('header presence needs a non-empty header set, not a bare object', () {
      final empty = SourceInspectContext(headers: SourceHeaders());
      final stocked = SourceInspectContext(headers: SourceHeaders(const <String, String>{'token': 't1'}));

      expect(empty.hasHeaders, isFalse, reason: 'an empty header set is no headers');
      expect(stocked.hasHeaders, isTrue);
    });

    test('metadata answers its keys and values', () {
      const context = SourceInspectContext(metadata: <String, Object?>{'line': 2, 'tag': 'hd'});

      expect(context.hasMetadata, isTrue);
      expect(context.hasMetadataKey('line'), isTrue);
      expect(context.hasMetadataKey('miss'), isFalse);
      expect(context.metadataValue('tag'), 'hd');
      expect(context.metadataValue('miss'), isNull);
    });

    test('withHeaders merges into an existing set', () {
      final base = SourceInspectContext(headers: SourceHeaders(const <String, String>{'token': 't1'}));

      final merged = base.withHeaders(SourceHeaders(const <String, String>{'region': 'cn'}));

      expect(merged.headers!.values, containsPair('token', 't1'));
      expect(merged.headers!.values, containsPair('region', 'cn'));
      expect(base.headers!.values, containsPair('token', 't1'), reason: 'the original is untouched');
    });

    test('metadata edits keep the rest and removal of a missing key is a no-op', () {
      const base = SourceInspectContext(metadata: <String, Object?>{'line': 2});

      final added = base.withMetadata('tag', 'hd');
      expect(added.metadataValue('line'), 2);
      expect(added.metadataValue('tag'), 'hd');

      final removed = added.withoutMetadata('line');
      expect(removed.hasMetadataKey('line'), isFalse);
      expect(removed.metadataValue('tag'), 'hd');

      // A missing key changes nothing, so the same context comes back.
      expect(identical(base, base.withoutMetadata('miss')), isTrue);
    });
  });

  group('SourceValidator', () {
    const validator = SourceValidator();

    test('a request with a uri passes', () {
      final result = validator.validateRequest(SourceRequest.fromUri(Uri.parse('https://example.com/live.m3u8')));

      expect(result.valid, isTrue);
      expect(result.hasErrors, isFalse);
    });

    test('a request with neither uri nor source id is refused', () {
      final result = validator.validateRequest(SourceRequest.of(id: RequestId('r1')));

      expect(result.valid, isFalse);
      expect(result.errors, <String>['Source request does not contain uri or source id']);
    });

    test('a negative timeout is refused', () {
      final result = validator.validateRequest(
        SourceRequest.of(
          id: RequestId('r1'),
          uri: Uri.parse('https://example.com/live.m3u8'),
          timeout: const Duration(seconds: -1),
        ),
      );

      expect(result.errors, <String>['Timeout cannot be negative']);
    });

    test('a well-formed descriptor passes', () {
      final result = validator.validateDescriptor(
        SourceDescriptor.of(
          id: SourceId('s1'),
          location: SourceLocation.network(Uri.parse('https://example.com/a.mp4')),
        ),
      );

      expect(result.valid, isTrue);
    });

    test('a descriptor answers each of its three refusals', () {
      final noLocation = validator.validateDescriptor(
        SourceDescriptor.of(id: SourceId('s1'), location: SourceLocation.empty()),
      );
      final noId = validator.validateDescriptor(
        SourceDescriptor.of(
          id: SourceId.unknown(),
          location: SourceLocation.network(Uri.parse('https://example.com/a.mp4')),
        ),
      );
      final negative = validator.validateDescriptor(
        SourceDescriptor.of(
          id: SourceId('s1'),
          location: SourceLocation.network(Uri.parse('https://example.com/a.mp4')),
          priority: -1,
        ),
      );

      expect(noLocation.errors, <String>['Source location is invalid']);
      expect(noId.errors, <String>['Source id is unknown']);
      expect(negative.errors, <String>['Source priority cannot be negative']);
    });

    test('requireValid throws with the collected errors', () {
      expect(
        () => validator.requireValidRequest(SourceRequest.of(id: RequestId('r1'))),
        throwsA(
          isA<SourceValidationException>().having(
            (error) => error.toString(),
            'toString',
            contains('does not contain uri or source id'),
          ),
        ),
      );
      expect(
        () => validator.requireValidDescriptor(
          SourceDescriptor.of(id: SourceId.unknown(), location: SourceLocation.empty()),
        ),
        throwsA(isA<SourceValidationException>()),
      );
    });
  });

  group('SourceRegistry', () {
    test('seeded registrations answer their counts and flags', () {
      final resolver = _YesResolver('r1');
      const inspector = _StubInspector();
      final registry = SourceRegistry(resolvers: [resolver], inspectors: [inspector]);

      expect(registry.resolverCount, 1);
      expect(registry.inspectorCount, 1);
      expect(registry.hasResolvers, isTrue);
      expect(registry.hasInspectors, isTrue);
      expect(registry.resolvers, <SourceResolver>[resolver]);
      expect(registry.inspectors, <SourceInspector>[inspector]);
    });

    test('the exposed lists are sealed', () {
      final registry = SourceRegistry(resolvers: [_YesResolver('r1')]);

      expect(() => registry.resolvers.add(_YesResolver('r2')), throwsUnsupportedError);
    });

    test('registering the same instance twice adds it once', () {
      final registry = SourceRegistry();
      final resolver = _YesResolver('r1');
      const inspector = _StubInspector();

      registry
        ..addResolver(resolver)
        ..addResolver(resolver)
        ..addInspector(inspector)
        ..addInspector(inspector);

      expect(registry.resolverCount, 1, reason: 'dedup is by instance, not by class');
      expect(registry.inspectorCount, 1);
    });

    test('removals answer whether they removed anything', () {
      final resolver = _YesResolver('r1');
      const inspector = _StubInspector();
      final registry = SourceRegistry(resolvers: [resolver], inspectors: [inspector]);

      expect(registry.removeResolver(resolver), isTrue);
      expect(registry.removeResolver(_YesResolver('r2')), isFalse);
      expect(registry.removeInspector(inspector), isTrue);
      expect(registry.hasResolvers, isFalse);
      expect(registry.hasInspectors, isFalse);
    });

    test('a created service owns its chains; later registry edits do not reach it', () {
      final registry = SourceRegistry(resolvers: [_YesResolver('r1')]);
      final service = registry.createService();

      expect(service.canResolve(_anySource()), isTrue);

      registry
        ..clearResolvers()
        ..clearInspectors();

      expect(service.canResolve(_anySource()), isTrue, reason: 'the service keeps the chains it was born with');
      expect(registry.hasResolvers, isFalse);
    });
  });
}

/// A resolver that supports everything and records its calls.
final class _YesResolver implements SourceResolver {
  _YesResolver(this.name);

  final String name;

  @override
  bool supports(PlayerSource source) => true;

  @override
  Future<ResolvedSource> resolve(PlayerSource source, {SourceResolveContext context = SourceResolveContext.empty}) {
    throw UnimplementedError('resolution is covered by the audit suite');
  }
}

/// An inspector that supports everything and never inspects.
final class _StubInspector implements SourceInspector {
  const _StubInspector();

  @override
  bool supports(ResolvedSource source) => true;

  @override
  Future<PlayerInfo> inspect(ResolvedSource source, {SourceInspectContext context = SourceInspectContext.empty}) {
    throw UnimplementedError('inspection is covered by the audit suite');
  }
}

PlayerSource _anySource() => PlayerSource.of(id: SourceId('s1'), uri: Uri.parse('https://example.com/a.mp4'));
