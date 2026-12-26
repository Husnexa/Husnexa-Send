import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:husnexa_send/engine.dart';
import 'package:husnexa_send/look.dart';
import 'package:husnexa_send/main.dart';
import 'package:husnexa_send/names.dart';
import 'package:husnexa_send/pages/guide.dart';
import 'package:husnexa_send/pages/guide_movie.dart';
import 'package:husnexa_send/pages/question.dart';
import 'package:husnexa_send/pages/sheets.dart';
import 'package:husnexa_send/pages/update_card.dart';
import 'package:husnexa_send/platform.dart';
import 'package:husnexa_send/state.dart';
import 'package:husnexa_send/store.dart';
import 'package:husnexa_send/update.dart';
import 'package:husnexa_send/words.dart';

final newer = AppUpdate('9.9.9', Uri.parse('https://x/y'), 5, 'ab', Uri.parse('https://x/s'));

/// Writes down what the app asks for.
class FakeEngine implements Engine {
  final commands = <(String, Map<String, Object?>)>[];
  int _job = 0;

  @override
  void listen(void Function(Map<String, dynamic>) onEvent) {}

  @override
  dynamic run(String command, [Map<String, Object?> arguments = const {}]) {
    commands.add((command, arguments));
    return switch (command) {
      'addresses' => ['192.168.1.5'],
      'send' || 'send_far' || 'receive_far' => ++_job,
      'code' => RegExp('AAAA').hasMatch(arguments['text']! as String) ? 'AAAA-BBBB-CCCC-DDDD' : null,
      'address' when !(arguments['address']! as String).startsWith('192') => throw const EngineError('bad_address'),
      _ => null,
    };
  }

  @override
  Future<dynamic> runLong(String command, [Map<String, Object?> arguments = const {}]) async =>
      command == 'web_start' ? ['http://192.168.1.5:48718/abcdefgh'] : run(command, arguments);

  Iterable<String> get names => commands.map((c) => c.$1);
}

Map<String, dynamic> job(int id, String phase, {bool sending = false, Map<String, dynamic> more = const {}}) => {
  'event': 'job',
  'id': id,
  'sending': sending,
  'far': false,
  'phase': phase,
  'peer': {'id': 'p1', 'name': 'Markhor', 'model': 'Samsung A54', 'kind': 'phone', 'mark': 'markhor'},
  'count': 2,
  'total': 3000000,
  'done': 0,
  'speed': 0,
  'deliveries': 0,
  'code': null,
  'text': null,
  'error': null,
  'direct': null,
  'files': [
    {'name': 'photo.jpg', 'size': 1000000},
    {'name': 'Trip/a.txt', 'size': 2000000},
  ],
  'saved': <String>[],
  ...more,
};

void main() {
  late Directory folder;
  late FakeEngine engine;
  late AppState state;
  final native = <String>[];

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    folder = Directory.systemTemp.createTempSync('husnexa-test-');
    engine = FakeEngine();
    native.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('husnexa'),
      (call) async {
        native.add(call.method);
        return null;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    state = AppState(
      engine: engine,
      native: NativeSide(),
      store: Store.open(folder.path)
        ..set('name', 'Shaheen')
        ..set('mark', 'shaheen'),
      places: {
        'home': folder.path,
        'downloads': r'C:\D',
        'pictures': r'C:\P',
        'videos': r'C:\V',
        'music': r'C:\M',
        'model': 'PC',
      },
    )..lang = Lang.english;
    engine.commands.clear();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  void devices() => state.onEngine({
    'event': 'devices',
    'devices': [
      {
        'id': 'p1',
        'name': 'Markhor',
        'model': 'Samsung A54',
        'kind': 'phone',
        'mark': 'markhor',
        'address': '192.168.1.7',
      },
    ],
  });

  Future<void> show(WidgetTester tester, [Size size = const Size(1040, 900)]) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(HusnexaApp(state: state));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> calm(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a device with a star is asked about like every other', (tester) async {
    state.toggleStar('p1');
    await show(tester);
    state.onEngine(job(7, 'decide'));
    await tester.pump();
    expect(find.text('Gazelle wants to send you files'), findsOneWidget);
    expect(find.text('You marked this device with a star'), findsOneWidget);
    expect(engine.names, isNot(contains('answer')));
    expect(native, contains('attention'));
    // It has just come up: a click that was meant for something else does not count.
    await tester.tap(find.text('Accept'), warnIfMissed: false);
    expect(engine.names, isNot(contains('answer')));
    await calm(tester);

    await tester.tap(find.text('Accept'));
    await tester.pump();
    final (_, answer) = engine.commands.lastWhere((c) => c.$1 == 'answer');
    expect(answer['job'], 7);
    expect((answer['folders']! as Map)['main'], r'C:\D\Husnexa Send');

    state.onEngine(
      job(
        7,
        'done',
        more: {
          'done': 3000000,
          'saved': [r'C:\D\photo (1).jpg', r'C:\D\Trip\a.txt'],
        },
      ),
    );
    await tester.pump();
    expect(find.textContaining('Received'), findsWidgets);
    expect(state.store.past.map((p) => (p.name, p.path)), [
      ('photo (1).jpg', r'C:\D\photo (1).jpg'),
      ('Trip', r'C:\D\Trip'),
    ]);
  });

  testWidgets('another device can have a name of my own choice', (tester) async {
    devices();
    await show(tester);
    Future<void> name(String text) async {
      await tester.tap(find.byTooltip('Your name for Gazelle'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField).last, text);
      await tester.tap(find.text('OK'));
      await tester.pump(const Duration(milliseconds: 400));
    }

    engine.commands.clear();
    await name(' Ali ka phone ');
    expect(find.text('Ali ka phone'), findsOneWidget);
    expect(find.text('Gazelle · Samsung A54'), findsOneWidget);
    expect(engine.commands, isEmpty, reason: 'nobody else hears of it');

    // The question and the list of files use it too, and it is still there after a restart.
    state.onEngine(job(7, 'decide'));
    await tester.pump();
    expect(find.text('Ali ka phone wants to send you files'), findsOneWidget);
    expect(find.text('Gazelle · Samsung A54'), findsWidgets);
    state.onEngine(
      job(
        7,
        'done',
        more: {
          'saved': [r'C:\D\photo.jpg', r'C:\D\Trip\a.txt'],
        },
      ),
    );
    expect(state.store.past.first.peer, 'Ali ka phone');
    expect(Store.open(folder.path).get<Map>('nicknames'), {'p1': 'Ali ka phone'});

    // Without a proven id nobody gets the name of a friend.
    state.onEngine(
      job(
        8,
        'decide',
        more: {
          'far': true,
          'peer': {'id': '', 'name': 'Markhor', 'mark': 'markhor'},
        },
      ),
    );
    expect(state.question!.peer!.name, 'Gazelle');
    state.onEngine(job(8, 'cancelled'));
    await tester.pump(const Duration(milliseconds: 400));

    // A long press or a right click opens the same window. Empty brings back the device's own name.
    await tester.longPress(find.text('Gazelle · Samsung A54'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, '');
    await tester.tap(find.text('OK'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Gazelle'), findsOneWidget);
    expect(find.text('Samsung A54'), findsOneWidget);
  });

  testWidgets('a device may send without a yes only while the owner allows it', (tester) async {
    devices();
    await show(tester);
    state.onEngine(job(7, 'decide'));
    await calm(tester);
    // Ticked and then declined: nothing is allowed.
    await tester.tap(find.text('Always accept files from Gazelle'));
    await tester.pump();
    await tester.tap(find.text('Decline'));
    expect(state.isAllowed('p1'), isFalse);
    state.onEngine(job(7, 'declined'));

    state.onEngine(job(8, 'decide'));
    await calm(tester);
    await tester.tap(find.text('Always accept files from Gazelle'));
    await tester.pump();
    await tester.tap(find.text('Accept'));
    await tester.pump();
    expect(state.isAllowed('p1'), isTrue);
    state.onEngine(job(8, 'done'));
    // It is still so after a restart.
    expect(Store.open(folder.path).get<List>('allowed'), hasLength(1));

    engine.commands.clear();
    native.clear();
    state.onEngine(job(9, 'decide'));
    state.onEngine(job(9, 'decide'));
    await tester.pump();
    expect(state.question, isNull);
    expect(engine.names, ['answer']);
    expect((engine.commands.single.$2['folders']! as Map)['main'], r'C:\D\Husnexa Send');
    expect(native, isEmpty);
    state.onEngine(job(9, 'done'));
    expect(native, contains('attention'), reason: 'what came without a question must not come unseen');

    // Others, browsers, senders with a code and texts still ask.
    for (final (id, more) in [
      (
        10,
        {
          'peer': {'id': 'p2', 'name': 'x', 'model': '', 'kind': 'pc', 'mark': ''},
        },
      ),
      (
        11,
        {
          'peer': {'id': '', 'name': 'Browser', 'model': '', 'kind': 'pc', 'mark': ''},
        },
      ),
      (12, {'far': true}),
      (13, {'count': 0, 'files': <Object>[], 'text': 'Hello'}),
    ]) {
      engine.commands.clear();
      state.onEngine(job(id, 'decide', more: more));
      expect(state.question?.id, id);
      expect(engine.names, isNot(contains('answer')));
      state.onEngine(job(id, 'cancelled', more: more));
    }

    // Switched off in the settings, it has to ask again.
    state.go(2);
    await tester.pump(const Duration(milliseconds: 400));
    final row = find.widgetWithText(SwitchListTile, 'Gazelle');
    await tester.ensureVisible(row);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(row).value, isTrue);
    await tester.tap(row);
    await tester.pump();
    expect(state.isAllowed('p1'), isFalse);
    expect(tester.widget<SwitchListTile>(row).value, isFalse);
    state.onEngine(job(14, 'decide'));
    expect(state.question?.id, 14);
    // Allowing the sender does not answer a question that is already open.
    state.allow(state.devices.single, true);
    state.onEngine(job(14, 'decide'));
    expect(state.question?.id, 14);
  });

  for (final size in const [Size(400, 820), Size(920, 700)]) {
    testWidgets('no device can hide the answer: ${size.width}', (tester) async {
      await show(tester, size);
      final long = 'W' * 300;
      state.onEngine(
        job(
          7,
          'decide',
          more: {
            'peer': {'id': 'p1', 'name': long, 'model': long, 'kind': 'phone', 'mark': ''},
            'text': long * 1000,
            'files': [
              for (var i = 0; i < 300; i++) {'name': '$long$i.exe', 'size': 1},
            ],
          },
        ),
      );
      await calm(tester);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('.exe').evaluate(), isNotEmpty);
      // A key that was meant for a text field is not a yes.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(engine.names, isNot(contains('answer')));
      await tester.tap(find.text('Decline'));
      expect(engine.commands.last.$2, {'job': 7});
    });
  }

  testWidgets('the question lies over the window with the QR code', (tester) async {
    await show(tester);
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(showWeb(context));
    await calm(tester);
    expect(find.text('http://192.168.1.5:48718/abcdefgh'), findsOneWidget);
    state.onEngine(job(7, 'decide'));
    await calm(tester);
    await tester.tap(find.text('Accept'));
    await tester.pump();
    expect(engine.names, contains('answer'));
  });

  testWidgets('finished transfers leave the home page, the others wait', (tester) async {
    await show(tester);
    final got = {
      'count': 1,
      'files': [
        {'name': 'a.pdf', 'size': 5},
      ],
      'saved': [r'C:\D\a.pdf'],
    };
    state
      ..onEngine(job(1, 'decide'))
      ..onEngine(job(1, 'done', more: got))
      ..onEngine(job(2, 'decide'))
      ..onEngine(job(2, 'done', more: {'count': 0, 'files': <Object>[], 'text': 'Hello'}))
      ..onEngine(job(3, 'connecting', sending: true))
      ..onEngine(job(3, 'failed', sending: true, more: {'error': 'lost'}));
    await tester.pump();
    await tester.pump(const Duration(seconds: 50));
    expect(state.jobs.map((j) => j.id), [3, 2, 1]);
    // Nobody sees the home page now, so the minute stands still.
    state.go(1);
    await tester.pump();
    await tester.pump(const Duration(seconds: 90));
    expect(state.jobs, hasLength(3));
    state.go(0);
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(state.jobs.map((j) => j.id), [3, 2]);
    expect(state.store.past.single.name, 'a.pdf');
  });

  testWidgets('the pictures of the guide fit in every language', (tester) async {
    for (final lang in Lang.values) {
      state.lang = lang;
      for (final movie in Movie.values) {
        for (var time = 0.0; time < movie.length; time += .7) {
          await tester.pumpWidget(
            MaterialApp(
              theme: look(Brightness.light),
              home: SizedBox(width: 300, child: MoviePicture(movie, time)),
            ),
          );
          expect(tester.takeException(), isNull, reason: '$lang $movie $time');
        }
      }
    }
  });

  testWidgets('the guide plays its pictures in turn and then rests', (tester) async {
    await show(tester, const Size(900, 2600));
    unawaited(showGuide(tester.element(find.byType(GuideHint))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    List<double> times() => [for (final p in tester.widgetList<MoviePicture>(find.byType(MoviePicture))) p.time];
    final still = [for (final movie in Movie.values) movie.end];
    final moved = <int>{};
    for (var second = 0; second < 80; second++) {
      await tester.pump(const Duration(seconds: 1));
      final now = [
        for (final (i, t) in times().indexed)
          if (t != still[i]) i,
      ];
      expect(now.length, lessThanOrEqualTo(1));
      moved.addAll(now);
    }
    expect(moved, {0, 1, 2});
    expect(times(), still);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.byType(MoviePicture).first);
    await tester.pump(const Duration(seconds: 2));
    expect(times().first, isNot(still.first));
    // A question comes in front of the guide.
    engine.commands.clear();
    state.onEngine(job(5, 'decide'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Accept').hitTestable());
    await tester.pump();
    expect(engine.commands, isNotEmpty);
  });

  testWidgets('the guide offers itself once and stays in the settings', (tester) async {
    await show(tester);
    await tester.tap(find.descendant(of: find.byType(GuideHint), matching: find.byTooltip('Close')));
    await tester.pump();
    expect(find.byType(GuideHint), findsNothing);
    expect(Store.open(folder.path).get<bool>('guide_seen'), isTrue);
    state.go(2);
    await tester.pump();
    await tester.ensureVisible(find.text('How to use the app'));
    await tester.tap(find.text('How to use the app'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Received files are listed under “My files”.'), findsOneWidget);
  });

  testWidgets('the app rests when nothing happens', (tester) async {
    state.onEngine({'event': 'devices', 'devices': <Object>[]});
    await show(tester);
    // Would never end with something turning on the page.
    await tester.pumpAndSettle();
    expect(find.textContaining('Both need the same Wi-Fi'), findsOneWidget);
  });

  testWidgets('files that come from elsewhere lead back to the home page', (tester) async {
    await show(tester);
    await tester.tap(find.text('Settings').first);
    await tester.pump();
    expect(state.page, 2);
    state.go(1);
    state.go(0);
    await tester.pump();
    expect(find.text('What do you want to send?'), findsOneWidget);
  });

  testWidgets('the keyboard shows where it is', (tester) async {
    await show(tester);
    bool ringed(Widget w) =>
        w is Material && w.shape is RoundedRectangleBorder && (w.shape! as RoundedRectangleBorder).side.width == 3;
    expect(find.byWidgetPredicate(ringed), findsNothing);
    var seen = false;
    for (var i = 0; i < 12 && !seen; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 300));
      seen = find.byWidgetPredicate(ringed).evaluate().length == 1;
    }
    expect(seen, isTrue);
  });

  test('names keep their ending in sight', () {
    expect(shortName('photo.jpg'), 'photo.jpg');
    expect(shortName('${'a' * 200}.jpg.exe'), endsWith('.jpg.exe'));
    expect(isProgram(r'C:\D\photo.jpg.EXE'), isTrue);
    expect(isProgram(r'C:\D\photo.jpg'), isFalse);
  });

  testWidgets('saying no', (tester) async {
    await show(tester);
    state.onEngine(job(7, 'decide'));
    await calm(tester);
    await tester.tap(find.text('Decline'));
    expect(engine.commands.last.$2, {'job': 7});
    state.onEngine(job(7, 'declined'));
    await tester.pump();
    expect(state.jobs, isEmpty);
  });

  testWidgets('pick, tap a device, watch it arrive', (tester) async {
    devices();
    await show(tester);
    state.put([const Pick(path: r'C:\x\film.mp4', name: 'film.mp4', size: 3000000)]);
    await tester.pump();
    expect(find.text('Now tap a device'), findsOneWidget);
    await tester.tap(find.text('Gazelle'));
    await tester.pump();
    final (command, sent) = engine.commands.last;
    expect((command, sent['to']), ('send', 'p1'));
    expect(sent['files'], [
      {'path': r'C:\x\film.mp4', 'name': 'film.mp4'},
    ]);
    expect(state.basketIsEmpty, isTrue);

    final files = [
      {'name': 'film.mp4', 'size': 3000000},
    ];
    state.onEngine(
      job(1, 'moving', sending: true, more: {'count': 1, 'files': files, 'done': 1500000, 'speed': 500000}),
    );
    await tester.pump();
    expect(find.textContaining('50 %'), findsOneWidget);
    expect(find.textContaining('3 s left'), findsOneWidget);
    state.onEngine(job(1, 'done', sending: true, more: {'count': 1, 'files': files, 'deliveries': 1}));
    await tester.pump();
    expect(find.textContaining('Sent'), findsWidgets);
    expect(state.store.past.single.sent, isTrue);
  });

  test('a file that cannot be read is named and nothing is lost', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('husnexa'),
      (call) async => call.method == 'hold' ? throw PlatformException(code: 'failed', message: '1') : null,
    );
    devices();
    state.put(const [
      Pick(uri: 'content://a', name: 'a.jpg', size: 1),
      Pick(uri: 'content://b', name: 'b.jpg', size: 1),
    ]);
    await expectLater(
      state.send(state.devices.single),
      throwsA(isA<EngineError>().having((e) => e.code, 'code', 'cannot_read: b.jpg')),
    );
    expect(state.basket, hasLength(2));
  });

  testWidgets('a failed transfer can be tried again', (tester) async {
    devices();
    state.putText('salaam');
    final first = await state.send(state.devices.single);
    await show(tester);
    state.onEngine(
      job(first.id, 'failed', sending: true, more: {'error': 'not_reachable', 'text': 'salaam', 'files': []}),
    );
    await tester.pump();
    expect(find.textContaining('cannot be reached'), findsOneWidget);
    await tester.tap(find.text('Send again'));
    await tester.pump();
    expect(engine.commands.last.$2['text'], 'salaam');
  });

  testWidgets('the far code is shown', (tester) async {
    state.putText('hello');
    final far = await state.sendFar();
    await show(tester, const Size(390, 800));
    state.onEngine({...job(far.id, 'code', sending: true), 'far': true, 'peer': null, 'code': 'AAAA-BBBB-CCCC-DDDD'});
    await tester.pump();
    expect(find.text('AAAA-BBBB-CCCC-DDDD'), findsOneWidget);
  });

  testWidgets('a wrong code and a wrong address are refused at once', (tester) async {
    await show(tester);
    await tester.tap(find.text('Receive with a code'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.enterText(find.byType(TextField).last, 'ABC');
    await tester.tap(find.text('Receive'));
    await tester.pump();
    expect(find.text('This is not a complete code'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'AAAA-BBBB-CCCC-DDDD');
    await tester.tap(find.text('Receive'));
    await tester.pump();
    expect(engine.names, contains('receive_far'));
  });

  for (final lang in Lang.values) {
    for (final size in const [Size(360, 640), Size(800, 600), Size(1040, 900)]) {
      testWidgets('all pages fit: ${lang.name} ${size.width}', (tester) async {
        state.lang = lang;
        devices();
        state.put([
          const Pick(
            path: r'C:\x\ek-bohat-hi-lambe-naam-wali-file-jo-khatam-nahi-hoti.mp4',
            name: 'ek-bohat-hi-lambe-naam-wali-file-jo-khatam-nahi-hoti.mp4',
            size: 3000000,
          ),
        ]);
        state.onEngine(job(3, 'decide'));
        state.onEngine(job(3, 'moving', more: {'speed': 1000000, 'direct': false}));
        state.store.remember([Past(name: 'a.jpg', size: 5, peer: 'K2', sent: false, time: DateTime.now())]);
        state.update = newer;
        await show(tester, size);
        for (final page in ['files', 'settings', 'home']) {
          await tester.tap(find.text(say(page)).hitTestable().last);
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
        }
        expect(find.byType(GuideHint), findsOneWidget);
        unawaited(showGuide(tester.element(find.byType(GuideHint))));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        final guide = find.byType(GuidePage);
        expect(guide, findsOneWidget);
        expect(find.descendant(of: guide, matching: find.textContaining('{}')), findsNothing);
        expect(find.descendant(of: guide, matching: find.textContaining(say('far_get'))), findsWidgets);
        state.onEngine(job(4, 'decide', more: {'text': 'salaam ' * 200}));
        await tester.pump();
        expect(find.descendant(of: find.byType(Question), matching: find.text(say('accept'))), findsOneWidget);
      });
    }
  }

  testWidgets('a new version is offered on the home page', (tester) async {
    await show(tester);
    expect(find.byType(UpdateCard), findsNothing);
    state.update = newer;
    state.go(0);
    await tester.pump();
    expect(find.text('Version 9.9.9 is available'), findsOneWidget);
    expect(find.text(say('update_stops')), findsNothing);
    state.onEngine(job(3, 'connecting', sending: true));
    state.onEngine(job(3, 'code', sending: true, more: {'code': 'AAAA-BBBB-CCCC-DDDD'}));
    await tester.pump();
    expect(find.text(say('update_stops')), findsOneWidget, reason: 'the code would stop working');
    await tester.runAsync(() async {
      await tester.tap(find.text('Update now'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Update now')).onPressed, isNull);
      // The tests have no internet.
      while (state.updateProgress != null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(find.text('There is no internet'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Update now')).onPressed, isNotNull);
    state.go(2);
    await tester.pump();
    expect(find.text('Version 9.9.9 is available'), findsOneWidget);
  });

  testWidgets('the question and the settings fit with large letters', (tester) async {
    devices();
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, const Size(360, 700));
    state.go(2);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.byType(SwitchListTile).first, 200, scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
    state.onEngine(job(7, 'decide'));
    await calm(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Accept').hitTestable(), findsOneWidget);
  });

  testWidgets('large letters fit too', (tester) async {
    devices();
    state.update = newer;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, const Size(360, 700));
    expect(tester.takeException(), isNull);
  });

  test('two devices never start with the same name, but a chosen name stays', () {
    state.store
      ..set('name', '')
      ..set('mark', 'markhor');
    devices();
    expect(state.mark, isNot(Mark.markhor));
    expect(engine.names, contains('rename'));
    state.rename('Gazelle', Mark.markhor);
    devices();
    expect(state.name, 'Gazelle');
  });

  testWidgets('every name has a picture of its own', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Wrap(children: [for (final m in Mark.values) MarkIcon(m)])));
    expect(tester.takeException(), isNull);
    for (final lang in Lang.values) {
      currentLang = lang;
      expect(Mark.values.map((m) => m.title).toSet(), hasLength(Mark.values.length));
    }
  });

  test('everybody reads names in their own language, but a typed name stays', () {
    devices(); // Calls itself Markhor.
    expect([state.name, state.devices.single.name], ['Falcon', 'Gazelle']);
    state.lang = Lang.spanish;
    expect([state.name, state.devices.single.name], ['Halcón', 'Gacela']);
    expect(engine.commands.last.$2['name'], 'Halcón');
    state.rename('Laptop de Ana', Mark.k2);
    state.lang = Lang.urdu;
    expect(state.name, 'Laptop de Ana');
    expect(state.devices.single.name, 'مارخور');
    state.rename('  ', Mark.k2);
    expect(state.name, 'کے ٹو');
  });

  test('a size keeps its order between Arabic letters', () {
    expect(saySize(2100000), '2.1 MB');
    currentLang = Lang.arabic;
    expect(saySize(2100000), '\u20662.1 MB\u2069');
    currentLang = Lang.french;
    expect([saySize(2100000), sayTime(5400)], ['2,1 Mo', '1,5 h']);
  });

  test('the language of the device is used if there is one', () {
    expect(Lang.ofSystem(const Locale('pt', 'BR')), Lang.portuguese);
    expect(Lang.ofSystem(const Locale('zh', 'CN')), Lang.chinese);
    expect(Lang.ofSystem(const Locale('en', 'PK')), Lang.english);
    expect(Lang.ofSystem(const Locale('sw')), Lang.english);
  });

  testWidgets('the language is chosen from a list', (tester) async {
    await show(tester);
    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('English'));
    await tester.tap(find.text('English'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Français'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.lang, Lang.french);
    expect(find.text('Paramètres'), findsWidgets);
  });

  for (final lang in Lang.values) {
    testWidgets('the windows with names and links fit: ${lang.name}', (tester) async {
      state.lang = lang;
      await show(tester, const Size(360, 640));
      Future<void> look(Finder open) async {
        await tester.ensureVisible(open);
        await tester.pump();
        await tester.tap(open);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pump(const Duration(milliseconds: 500));
      }

      devices();
      state.nickname(state.devices.single, 'W' * 30);
      await tester.pump();
      await look(find.byTooltip(say('nickname', [state.devices.single.ownName])));
      state.nickname(state.devices.single, '');
      await tester.pump();
      await look(find.text(say('far_get')));
      await look(find.text(say('web')));
      await tester.tap(find.text(say('settings')).hitTestable().last);
      await tester.pump(const Duration(milliseconds: 300));
      await look(find.text(state.name).last);
      await look(find.text(lang.title));
    });
  }

  test('every text exists in all languages with the same gaps', () {
    // The message with the code names the button to press.
    for (final lang in Lang.values) {
      expect(lang.words['code_share'], contains(lang.words['far_get']), reason: lang.name);
    }
    int gaps(String text) => '{}'.allMatches(text).length;
    for (final lang in Lang.values) {
      expect(lang.words.keys, unorderedEquals(Lang.english.words.keys), reason: lang.name);
      for (final MapEntry(:key, :value) in lang.words.entries) {
        expect(value.trim(), isNotEmpty, reason: '${lang.name} $key');
        expect(gaps(value), gaps(Lang.english.words[key]!), reason: '${lang.name} $key');
      }
    }
  });

  test('the memory survives a broken file', () {
    final store = Store.open(folder.path)..set('name', 'K2');
    store.set('x', 1);
    File('${folder.path}/husnexa.json').writeAsStringSync('{broken');
    expect(Store.open(folder.path).get<String>('name'), 'K2');
  });

  test('updates', () {
    final release = {
      'tag_name': 'v1.2.0',
      'assets': [
        {'name': 'x-Setup.exe', 'digest': 'sha256:ab', 'browser_download_url': 'https://x/y', 'size': 5},
        {'name': 'x-Setup.exe.sig', 'digest': null, 'browser_download_url': 'https://x/s', 'size': 128},
        {'name': 'x-unsigned.exe', 'digest': 'sha256:cd', 'browser_download_url': 'https://x/y', 'size': 5},
        {'name': 'x-bad.exe', 'digest': null, 'browser_download_url': 'https://x/y', 'size': 5},
      ],
    };
    expect(AppUpdate.read(release, current: '1.0.0', ending: '-Setup.exe')!.sha256, 'ab');
    expect(AppUpdate.read(release, current: '1.0.0', ending: '-unsigned.exe'), isNull);
    expect(AppUpdate.read(release, current: '1.2.0', ending: '-Setup.exe'), isNull);
    expect(AppUpdate.read(release, current: '1.0.0', ending: '-bad.exe'), isNull);
    expect(isNewer('1.10.0', '1.9.9'), isTrue);
    expect(isNewer('1.0', '1.0.0'), isFalse);
  });
}
