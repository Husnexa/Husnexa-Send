import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import 'engine.dart';
import 'names.dart';
import 'platform.dart';
import 'store.dart';
import 'update.dart';
import 'words.dart';

/// What the owner of this device calls the others, by their proven id. Nobody else sees it.
Map<String, String> _nicknames = {};

class Device {
  final String id, model, kind, address;

  /// As the other device sent it.
  final String _name;
  final Mark? mark;

  Device.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      _name = j['name'] as String,
      model = j['model'] as String? ?? '',
      kind = j['kind'] as String? ?? '',
      address = j['address'] as String? ?? '',
      mark = Mark.find(j['mark'] as String?);

  Map<String, dynamic> toJson() => {'id': id, 'name': _name, 'model': model, 'kind': kind, 'mark': ?mark?.name};

  String get name => _nicknames[id] ?? ownName;

  /// What stands below the name. A nickname never hides what the device calls itself.
  String get about => [if (name != ownName) ownName, if (model.isNotEmpty) model].join(' · ');

  /// The engine calls a sender without the app "Browser".
  String get ownName => mark == null && _name == 'Browser' ? say('browser') : Mark.shown(_name, mark);
  bool get isPhone => kind == 'phone';
}

class FileInfo {
  final String name;
  final int size;

  FileInfo.fromJson(Map<String, dynamic> j) : name = j['name'] as String, size = j['size'] as int;
}

/// One transfer. The engine sends the whole state again and again.
class Job {
  final int id;
  final bool sending, far;

  /// Nobody was asked, the owner allows this sender.
  bool allowed = false;
  String phase = 'connecting';
  Device? peer;
  int count = 0, total = 0, done = 0, speed = 0, deliveries = 0;
  String? code, text, error;
  bool? direct;
  List<FileInfo> files = const [];
  List<String> saved = const [];

  /// What was picked, to send it again.
  final List<Pick> picks;
  List<int> held = const [];

  Job(this.id, {required this.sending, required this.far, this.picks = const []});

  void update(Map<String, dynamic> j) {
    phase = j['phase'] as String;
    if (j['peer'] case final Map<String, dynamic> p) peer = Device.fromJson(p);
    count = j['count'] as int;
    total = j['total'] as int;
    done = j['done'] as int;
    speed = j['speed'] as int;
    deliveries = j['deliveries'] as int;
    // The user put the code away after it had done its work.
    if (phase == 'cancelled' && deliveries > 0) phase = 'done';
    code = j['code'] as String?;
    text = j['text'] as String?;
    error = j['error'] as String?;
    direct = j['direct'] as bool?;
    // Left out while the bytes run.
    final list = j['files'] as List;
    if (list.isNotEmpty) files = [for (final f in list) FileInfo.fromJson(f as Map<String, dynamic>)];
    saved = (j['saved'] as List).cast<String>();
  }

  /// Whether the home page may put it away by itself. A failure needs the user, and a received text is nowhere else.
  bool get canGo => phase == 'cancelled' || phase == 'done' && (sending || text == null);
  bool get isOver => const {'done', 'declined', 'cancelled', 'failed'}.contains(phase);
  double get progress => total == 0 ? 0 : (done / total).clamp(0, 1);
  int? get secondsLeft => phase == 'moving' && speed > 0 ? ((total - done) / speed).ceil() : null;

  /// The name of the first file, or of the folder that contains it.
  String get title => files.isEmpty ? '' : files.first.name.split('/').first;
}

/// The files are grouped by what the user sees: single files and whole folders.
List<({String name, int size, int count, List<int> indexes})> groupFiles(List<FileInfo> files) {
  final groups = <String, ({int size, List<int> indexes})>{};
  for (final (index, file) in files.indexed) {
    final parts = file.name.split('/');
    final key = parts.length > 1 ? '${parts.first}/' : '$index:${file.name}';
    final old = groups[key];
    groups[key] = (size: (old?.size ?? 0) + file.size, indexes: [...?old?.indexes, index]);
  }
  return [
    for (final MapEntry(:key, :value) in groups.entries)
      (
        name: files[value.indexes.first].name.split('/').first,
        size: value.size,
        count: key.endsWith('/') ? value.indexes.length : 1,
        indexes: value.indexes,
      ),
  ];
}

class AppState extends ChangeNotifier {
  final Engine engine;
  final NativeSide native;
  final Store store;

  /// Folders of the system.
  final Map<String, String> places;

  List<Device> devices = const [];
  final Map<int, Job> _jobs = {};

  /// What the user picked to send.
  final List<Pick> basket = [];
  String? basketText;
  bool dragging = false;

  /// Which of the pages is open: home, files, settings.
  int page = 0;
  AppUpdate? update;

  /// How much of the update is here, from 0 to 1, while it is being fetched.
  double? updateProgress;

  /// Why the update did not work.
  String? updateNote;
  DateTime _lookedForUpdate = DateTime(0);
  Timer? _progressNote;

  AppState({required this.engine, required this.native, required this.store, required this.places}) {
    currentLang = lang;
    _nicknames = {...?store.get<Map>('nicknames')?.cast<String, String>()};
    if (store.get<String>('mark') == null) store.set('mark', Mark.random().name);
  }

  static Future<AppState> start() async {
    final native = NativeSide();
    final places = await native.info();
    final state = AppState(engine: NativeEngine(), native: native, store: Store.open(places['home']!), places: places);
    native.listen(state._onNative);
    state.engine.listen(state.onEngine);
    await state.engine.runLong('start', {'home': places['home'], 'me': state._me, 'visible': state.visible});
    unawaited(state._tidy(state.saveFolder));
    await state._applyStay();
    await native.ready();
    // Without the notes nobody would see a question while another app is open.
    if (Platform.isAndroid && state.stay) unawaited(native.askPermissions());
    unawaited(state._watchForUpdate());
    // The app may stay open for weeks. The clock stands still while the device sleeps, so it only looks at the time.
    Timer.periodic(const Duration(minutes: 30), (_) => state._watchForUpdate());
    return state;
  }

  Map<String, String> get _me => {
    'name': name,
    'mark': mark.name,
    'model': places['model'] ?? '',
    'kind': Platform.isAndroid ? 'phone' : 'pc',
  };

  List<String> _addresses = const [];
  DateTime _asked = DateTime(0);

  /// Asked again only every few seconds, because pages are rebuilt all the time during a transfer.
  List<String> get addresses {
    if (DateTime.now().difference(_asked).inSeconds > 3) {
      _asked = DateTime.now();
      _addresses = (engine.run('addresses') as List).cast<String>();
    }
    return _addresses;
  }

  // Settings

  /// Empty in the memory as long as the user has not typed a name.
  String get name {
    final typed = store.get<String>('name') ?? '';
    return typed.isEmpty ? mark.title : Mark.shown(typed, mark);
  }

  Mark get mark => Mark.find(store.get('mark')) ?? Mark.shaheen;
  Lang get lang =>
      Lang.values.where((l) => l.name == store.get<String>('lang')).firstOrNull ??
      Lang.ofSystem(WidgetsBinding.instance.platformDispatcher.locale);
  ThemeMode get theme =>
      ThemeMode.values.where((t) => t.name == store.get<String>('theme')).firstOrNull ?? ThemeMode.system;
  bool get visible => store.get('visible') ?? true;
  bool get sort => store.get('sort') ?? Platform.isAndroid;
  bool get stay => store.get('stay') ?? true;
  bool get guideSeen => store.get('guide_seen') ?? false;
  bool get autoUpdate => store.get('auto_update') ?? true;
  String get saveFolder => store.get('folder') ?? '${places['downloads']}${Platform.pathSeparator}Husnexa Send';

  void _set(String key, Object? value) {
    store.set(key, value);
    notifyListeners();
  }

  void rename(String name, Mark mark) {
    final clean = name.trim();
    store
      ..set('name', mark.isCalled(clean) ? '' : clean)
      ..set('mark', mark.name)
      ..set('named', true);
    engine.run('rename', {'name': this.name, 'mark': mark.name});
    notifyListeners();
  }

  /// The first name is drawn by lot. If somebody here already has it, this device takes a free one.
  /// After that the name stays, so that nobody has to look for a device again.
  void _settleName() {
    if (devices.isEmpty || store.get<bool>('named') == true) return;
    final taken = {for (final d in devices) d.ownName};
    final free = Mark.values.where((m) => !taken.contains(m.title)).toList()..shuffle();
    if (taken.contains(name) && free.isNotEmpty) {
      rename('', free.first);
    } else {
      store.set('named', true);
    }
  }

  set lang(Lang value) {
    currentLang = value;
    _set('lang', value.name);
    engine.run('rename', {'name': name, 'mark': mark.name});
    unawaited(_applyStay());
  }

  set theme(ThemeMode value) => _set('theme', value.name);
  set visible(bool value) {
    engine.run('visible', {'visible': value});
    _set('visible', value);
  }

  set guideSeen(bool value) => _set('guide_seen', value);
  set sort(bool value) => _set('sort', value);
  set autoUpdate(bool value) => _set('auto_update', value);
  set saveFolder(String value) {
    final old = saveFolder;
    _set('folder', value);
    if (old != value) unawaited(_tidy(old, all: true));
  }

  /// Unfinished files that nobody will continue.
  Future<void> _tidy(String folder, {bool all = false}) =>
      engine.runLong('tidy', {'folder': folder, 'all': all}).then((_) {}, onError: (_) {});

  set stay(bool value) {
    _set('stay', value);
    unawaited(_applyStay());
  }

  Future<void> _applyStay() => native.stay(stay, text: say('ready'), open: say('tray_open'), quit: say('tray_quit'));

  Map<String, Object> get _folders {
    final inside = Platform.isAndroid ? '/Husnexa Send' : '';
    return {
      'main': saveFolder,
      'kinds': {
        if (sort) ...{
          'photo': '${places['pictures']}$inside',
          'video': '${places['videos']}$inside',
          'music': '${places['music']}$inside',
        },
      },
    };
  }

  // Stars. They only mark a device: its files need a yes like all others.

  Set<String> get _stars => {...?store.get<List>('stars')?.cast<String>()};
  bool hasStar(String id) => id.isNotEmpty && _stars.contains(id);
  void toggleStar(String id) {
    final stars = _stars;
    if (!stars.remove(id)) stars.add(id);
    _set('stars', stars.toList());
    _sortDevices();
  }

  /// Calls another device by a name of the owner's choice. An empty one brings back its own.
  void nickname(Device device, String name) {
    if (device.id.isEmpty) return;
    final clean = name.trim();
    if (clean.isEmpty || clean == device.ownName) {
      _nicknames.remove(device.id);
    } else {
      _nicknames[device.id] = clean;
    }
    store.set('nicknames', _nicknames);
    _sortDevices();
  }

  // Devices that may send without a yes. The owner of this device allows each of them.

  List<Device> get allowed => [
    for (final d in store.get<List>('allowed') ?? const []) Device.fromJson(d as Map<String, dynamic>),
  ];

  /// The engine has proven who the sender is. A browser and a sender with a code have no proven id: they always ask.
  bool isAllowed(String id) => id.isNotEmpty && allowed.any((d) => d.id == id);

  void allow(Device device, bool yes) {
    if (device.id.isEmpty) return;
    // Later nobody may be there to answer Android.
    if (yes && Platform.isAndroid) unawaited(native.askPermissions());
    _set('allowed', [
      for (final d in allowed)
        if (d.id != device.id) d.toJson(),
      if (yes) device.toJson(),
    ]);
  }

  void _sortDevices() {
    devices = [...devices]
      ..sort((a, b) {
        final stars = (hasStar(b.id) ? 1 : 0) - (hasStar(a.id) ? 1 : 0);
        return stars != 0 ? stars : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    notifyListeners();
  }

  // Basket

  void go(int to) {
    page = to;
    notifyListeners();
  }

  void put(Iterable<Pick> picks) {
    final known = basket.map((p) => p.key).toSet();
    basket.addAll(picks.where((p) => known.add(p.key)));
    notifyListeners();
  }

  void putText(String text) {
    basketText = text.trim().isEmpty ? null : text;
    notifyListeners();
  }

  void takeOut(Pick pick) {
    basket.remove(pick);
    notifyListeners();
  }

  void emptyBasket() {
    basket.clear();
    basketText = null;
    notifyListeners();
  }

  bool get basketIsEmpty => basket.isEmpty && basketText == null;

  // Transfers

  /// The newest first.
  List<Job> get jobs => _jobs.values.toList().reversed.toList();
  Job? job(int id) => _jobs[id];

  /// Something is being sent or received, or somebody may still come with a code.
  bool get isBusy => _jobs.values.any((j) => !j.isOver);
  Job? get question => _jobs.values.where((j) => j.phase == 'decide').firstOrNull;

  Future<List<int>> _hold(List<String> uris, List<Pick> picks) async {
    try {
      return await native.hold(uris);
    } on PlatformException catch (e) {
      // The number of the file that could not be opened.
      final bad = uris.elementAtOrNull(int.tryParse(e.message ?? '') ?? -1);
      throw EngineError('cannot_read: ${picks.where((p) => p.uri == bad).firstOrNull?.name ?? ''}');
    }
  }

  Future<(List<Map<String, Object>>, List<int>)> _sources(List<Pick> picks) async {
    final uris = [
      for (final p in picks)
        if (p.path == null) p.uri!,
    ];
    final held = uris.isEmpty ? <int>[] : await _hold(uris, picks);
    var next = 0;
    final sources = [
      for (final p in picks)
        if (p.path case final path?) {'path': path, 'name': p.name} else {'fd': held[next++], 'name': p.name},
    ];
    return (sources, held);
  }

  Future<Job> _send(String command, List<Pick> picks, String? text, [Map<String, Object> more = const {}]) async {
    final (sources, held) = await _sources(picks);
    final int id = engine.run(command, {'files': sources, 'text': text, ...more});
    final job = _jobs.putIfAbsent(id, () => Job(id, sending: true, far: command == 'send_far', picks: picks))
      ..held = held;
    notifyListeners();
    return job;
  }

  /// The basket is empty at once, so that a second tap does not send everything twice.
  Future<Job> _sendBasket(String command, [Map<String, Object> more = const {}]) async {
    final (picks, text) = ([...basket], basketText);
    emptyBasket();
    try {
      return await _send(command, picks, text, more);
    } on Object {
      put(picks);
      basketText ??= text;
      notifyListeners();
      rethrow;
    }
  }

  /// Sends the basket to a device nearby.
  Future<Job> send(Device to) => _sendBasket('send', {'to': to.id});

  Future<Job> sendFar() => _sendBasket('send_far');

  Job receiveFar(String code) {
    final int id = engine.run('receive_far', {'code': code});
    final job = _jobs[id] = Job(id, sending: false, far: true);
    notifyListeners();
    return job;
  }

  String? findCode(String text) => engine.run('code', {'text': text}) as String?;

  Future<void> answer(Job job, bool yes) async {
    if (yes && Platform.isAndroid) await native.askPermissions();
    engine.run('answer', {'job': job.id, if (yes) 'folders': _folders});
  }

  void cancel(Job job) => engine.run('cancel', {'job': job.id});

  void forget(Job job) {
    engine.run('forget', {'job': job.id});
    _jobs.remove(job.id);
    notifyListeners();
  }

  Future<Job> again(Job old) {
    forget(old);
    return old.far ? _send('send_far', old.picks, old.text) : _send('send', old.picks, old.text, {'to': old.peer!.id});
  }

  // The page for devices without the app

  List<int> _webHeld = const [];

  Future<List<String>> startWeb() async {
    if (Platform.isAndroid) await native.askPermissions();
    final (sources, held) = await _sources(basket);
    _webHeld = held;
    final List links = await engine.runLong('web_start', {'files': sources});
    return links.cast();
  }

  void stopWeb() {
    engine.run('web_stop');
    if (_webHeld.isNotEmpty) unawaited(native.release(_webHeld));
    _webHeld = const [];
  }

  // Events

  void onEngine(Map<String, dynamic> event) {
    switch (event['event']) {
      case 'devices':
        devices = [for (final d in event['devices'] as List) Device.fromJson(d as Map<String, dynamic>)];
        _sortDevices();
        _settleName();
      case 'job':
        _onJob(event);
    }
    notifyListeners();
  }

  void _onJob(Map<String, dynamic> event) {
    final id = event['id'] as int;
    final known = _jobs[id];
    // Late news of a transfer the user has already put away.
    if (known == null && event['phase'] != 'decide' && event['phase'] != 'connecting') return;
    if (known == null && event['sending'] == false && event['phase'] == 'connecting') return;
    final job = known ?? (_jobs[id] = Job(id, sending: event['sending'] as bool, far: event['far'] as bool));
    final (before, delivered) = (job.phase, job.deliveries);
    job.update(event);
    // A text is only shown, there is nothing to allow. A question that is already open stays open.
    if (job.phase == 'decide' && before != 'decide' && !job.allowed) {
      job.allowed = !job.far && job.count > 0 && isAllowed(job.peer?.id ?? '');
      if (job.allowed) engine.run('answer', {'job': id, 'folders': _folders});
    }
    if (job.phase == 'decide' && job.allowed) {
      job.phase = 'connecting';
    } else if (job.phase == 'decide' && before != 'decide') {
      final key = job.count == 0 ? 'wants_text' : 'wants_files';
      final text = job.count == 0 ? startOf(job.text ?? '', 200) : _summary(job);
      unawaited(native.attention(say(key, [job.peer?.name ?? '']), text));
    }
    if (job.sending && job.deliveries > delivered) _rememberSent(job);
    if (job.isOver && before != job.phase) {
      if (!job.sending && job.phase == 'done') _rememberReceived(job);
      // What came without a question must not come unseen.
      if (job.allowed && job.phase == 'done') {
        unawaited(native.attention(say('from', [job.peer!.name]), '${say('done_got')} · ${_summary(job)}'));
      }
      if (job.held.isNotEmpty) {
        unawaited(native.release(job.held));
        job.held = const [];
      }
      // Nothing to see in a question that has gone away.
      if (before == 'decide' && job.phase != 'done') {
        _jobs.remove(id);
        engine.run('forget', {'job': id});
      }
    }
    _keepAwake();
  }

  String _summary(Job job) => '${sayCount(job.count)} · ${saySize(job.total)}';

  /// Tells Android about the work, at most once a second.
  void _keepAwake() {
    if (!Platform.isAndroid || _progressNote != null) return;
    _progressNote = Timer(const Duration(milliseconds: 900), () {
      _progressNote = null;
      final active = _jobs.values.where((j) => !j.isOver && j.phase != 'decide').toList();
      if (active.isEmpty) {
        unawaited(native.working(null));
      } else {
        final total = active.fold(0, (sum, j) => sum + j.total), done = active.fold(0, (sum, j) => sum + j.done);
        unawaited(native.working(say('note_receiving'), total == 0 ? 0 : done * 100 ~/ total));
      }
    });
  }

  void _remember(List<Past> items) => store.remember(items);

  void _rememberReceived(Job job) {
    if (job.saved.length != job.files.length) return;
    final peer = job.peer?.name ?? '';
    _remember([
      for (final group in groupFiles(job.files))
        Past(
          name: group.count > 1 || job.files[group.indexes.first].name.contains('/')
              ? group.name
              : baseName(job.saved[group.indexes.first]),
          path: _top(job.saved[group.indexes.first], job.files[group.indexes.first].name),
          size: group.size,
          count: group.count,
          peer: peer,
          sent: false,
          time: DateTime.now(),
        ),
    ]);
    if (Platform.isAndroid && job.saved.isNotEmpty) unawaited(native.announce(job.saved));
  }

  /// The folder that a file of a sent folder ended up in, or the file itself.
  static String _top(String saved, String name) {
    var path = saved;
    for (var i = name.split('/').length; i > 1; i--) {
      path = File(path).parent.path;
    }
    return path;
  }

  void _rememberSent(Job job) {
    final peer = job.peer?.name ?? '';
    _remember([
      for (final pick in job.picks)
        if (!pick.name.contains('/'))
          Past(
            name: pick.name,
            path: pick.path,
            uri: pick.uri,
            size: pick.size ?? (job.picks.length == 1 ? job.total : 0),
            peer: peer,
            sent: true,
            time: DateTime.now(),
          ),
    ]);
  }

  void removePast(Past item) {
    store
      ..past.remove(item)
      ..save();
    notifyListeners();
  }

  void clearPast() {
    store
      ..past.clear()
      ..save();
    notifyListeners();
  }

  Future<void> _onNative(String event, dynamic value) async {
    switch (event) {
      case 'files':
        dragging = false;
        page = 0;
        put([for (final f in value as List) f is String ? Pick.ofPath(f) : Pick.fromMap(f as Map)]);
      case 'text':
        page = 0;
        putText(value as String);
      case 'drag':
        dragging = value as bool;
        // Whoever drops files wants to see where they go.
        if (dragging) page = 0;
        notifyListeners();
      case 'closing':
        await engine.runLong('stop');
    }
  }

  // Updates

  Future<bool> lookForUpdate() async {
    update = await findUpdate();
    _lookedForUpdate = DateTime.now();
    notifyListeners();
    return update != null;
  }

  Future<void> _watchForUpdate() async {
    if (!autoUpdate || updateProgress != null || DateTime.now().difference(_lookedForUpdate).inHours < 6) return;
    try {
      await lookForUpdate();
    } on Object {
      // Without internet it tries again next time.
    }
  }

  /// Fetches the update and starts it. On a PC the app then closes, and the setup opens it again.
  Future<void> installUpdate() async {
    if (updateProgress != null) return;
    updateNote = null;
    updateProgress = 0;
    notifyListeners();
    try {
      final file = await downloadUpdate(update!, engine, (p) {
        // Rebuilding the page for every little piece would be a waste.
        if (p - updateProgress! < 0.01 && p < 1) return;
        updateProgress = p;
        notifyListeners();
      });
      if (await native.update(file) && !Platform.isAndroid) await native.quit();
    } on FormatException {
      updateNote = say('update_bad');
    } on FileSystemException catch (e) {
      updateNote = say('error_cannot_save', [e.path ?? '']);
    } on IOException {
      updateNote = say('error_no_internet');
    } on Object catch (e) {
      updateNote = sayError('$e');
    }
    updateProgress = null;
    notifyListeners();
  }
}

/// Gives the state to the pages and rebuilds them when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
