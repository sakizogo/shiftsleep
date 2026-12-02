// N209 3/5：保存先（SAF）の channel の結果が、Dart の結果にどう写るかのテスト
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/document_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  const channel = DocumentChannel();

  /// channel の返事を決める（例外を投げれば PlatformException などとして届く）
  void answer(Object? Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(documentMethodChannel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(documentMethodChannel, null));

  final bytes = Uint8List.fromList([0x7B, 0x7D]);

  Future<DocumentSaveOutcome> save() =>
      channel.createDocument(fileName: 'shiftsleep-20261202-0930.json', mimeType: transferMimeType, bytes: bytes);

  group('createDocument', () {
    test('channel の名前は com.sakizoapps.shiftsleep/documents', () {
      expect(documentMethodChannel.name, 'com.sakizoapps.shiftsleep/documents');
    });

    test('fileName・mimeType・bytes を渡す', () async {
      answer((_) => {'status': 'saved'});
      await save();
      expect(calls.single.method, 'createDocument');
      expect(calls.single.arguments, {
        'fileName': 'shiftsleep-20261202-0930.json',
        'mimeType': 'application/json',
        'bytes': bytes,
      });
    });

    test('saved → saved', () async {
      answer((_) => {'status': 'saved'});
      expect(await save(), DocumentSaveOutcome.saved);
    });

    test('cancelled → cancelled', () async {
      answer((_) => {'status': 'cancelled'});
      expect(await save(), DocumentSaveOutcome.cancelled);
    });

    test('ALREADY_ACTIVE → alreadyActive', () async {
      answer((_) => throw PlatformException(code: 'ALREADY_ACTIVE'));
      expect(await save(), DocumentSaveOutcome.alreadyActive);
    });

    test('WRITE_FAILED → writeFailed', () async {
      answer((_) => throw PlatformException(code: 'WRITE_FAILED', details: 'disk full'));
      expect(await save(), DocumentSaveOutcome.writeFailed);
    });

    test('そのほかのエラーコード（NO_PICKER・BAD_ARGS）→ failed', () async {
      for (final code in ['NO_PICKER', 'BAD_ARGS']) {
        answer((_) => throw PlatformException(code: code));
        expect(await save(), DocumentSaveOutcome.failed, reason: code);
      }
    });

    test('知らない返事（null・知らない status・Map でない）→ failed', () async {
      for (final reply in <Object?>[null, {'status': 'unknown'}, 'saved']) {
        answer((_) => reply);
        expect(await save(), DocumentSaveOutcome.failed, reason: '$reply');
      }
    });

    test('channel がない（MissingPluginException）→ failed（例外は外に出さない）', () async {
      messenger.setMockMethodCallHandler(documentMethodChannel, null);
      expect(await save(), DocumentSaveOutcome.failed);
    });
  });

  group('openDocument', () {
    test('maxBytes を渡す（省略すると transferMaxBytes）', () async {
      answer((_) => {'status': 'cancelled'});
      await channel.openDocument();
      await channel.openDocument(maxBytes: 100);
      expect(calls.map((c) => c.method), ['openDocument', 'openDocument']);
      expect(calls[0].arguments, {'maxBytes': transferMaxBytes});
      expect(calls[1].arguments, {'maxBytes': 100});
    });

    test('opened → opened と中身', () async {
      answer((_) => {'status': 'opened', 'bytes': bytes});
      final result = await channel.openDocument();
      expect(result.outcome, DocumentOpenOutcome.opened);
      expect(result.bytes, bytes);
    });

    test('opened でも中身がない・型が違う → failed', () async {
      for (final reply in <Object?>[{'status': 'opened'}, {'status': 'opened', 'bytes': 'text'}]) {
        answer((_) => reply);
        final result = await channel.openDocument();
        expect(result.outcome, DocumentOpenOutcome.failed, reason: '$reply');
        expect(result.bytes, isNull);
      }
    });

    test('opened でも maxBytes を超えていれば tooLarge', () async {
      answer((_) => {'status': 'opened', 'bytes': Uint8List(11)});
      expect((await channel.openDocument(maxBytes: 10)).outcome, DocumentOpenOutcome.tooLarge);
    });

    test('ちょうど maxBytes なら opened', () async {
      answer((_) => {'status': 'opened', 'bytes': Uint8List(10)});
      expect((await channel.openDocument(maxBytes: 10)).outcome, DocumentOpenOutcome.opened);
    });

    test('cancelled → cancelled（中身なし）', () async {
      answer((_) => {'status': 'cancelled'});
      final result = await channel.openDocument();
      expect(result.outcome, DocumentOpenOutcome.cancelled);
      expect(result.bytes, isNull);
    });

    test('TOO_LARGE → tooLarge', () async {
      answer((_) => throw PlatformException(code: 'TOO_LARGE', details: 30000000));
      expect((await channel.openDocument()).outcome, DocumentOpenOutcome.tooLarge);
    });

    test('ALREADY_ACTIVE → alreadyActive', () async {
      answer((_) => throw PlatformException(code: 'ALREADY_ACTIVE'));
      expect((await channel.openDocument()).outcome, DocumentOpenOutcome.alreadyActive);
    });

    test('そのほかのエラーコード（READ_FAILED・NO_PICKER・BAD_ARGS）→ failed', () async {
      for (final code in ['READ_FAILED', 'NO_PICKER', 'BAD_ARGS']) {
        answer((_) => throw PlatformException(code: code));
        expect((await channel.openDocument()).outcome, DocumentOpenOutcome.failed, reason: code);
      }
    });

    test('知らない返事（null・知らない status）→ failed', () async {
      for (final reply in <Object?>[null, {'status': 'saved'}]) {
        answer((_) => reply);
        expect((await channel.openDocument()).outcome, DocumentOpenOutcome.failed, reason: '$reply');
      }
    });

    test('channel がない（MissingPluginException）→ failed（例外は外に出さない）', () async {
      messenger.setMockMethodCallHandler(documentMethodChannel, null);
      expect((await channel.openDocument()).outcome, DocumentOpenOutcome.failed);
    });
  });

  group('appVersion', () {
    test('getAppVersion の文字列を返す', () async {
      answer((_) => '1.0.0+4');
      expect(await channel.appVersion(), '1.0.0+4');
      expect(calls.single.method, 'getAppVersion');
    });

    test('空・文字列でない → null', () async {
      for (final reply in <Object?>['', null, 4]) {
        answer((_) => reply);
        expect(await channel.appVersion(), isNull, reason: '$reply');
      }
    });

    test('エラー・channel がない → null（例外は外に出さない）', () async {
      answer((_) => throw PlatformException(code: 'VERSION_FAILED'));
      expect(await channel.appVersion(), isNull);
      messenger.setMockMethodCallHandler(documentMethodChannel, null);
      expect(await channel.appVersion(), isNull);
    });
  });
}
