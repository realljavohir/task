import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// ======================= MODEL =======================

enum Repeat { none, daily, weekly, monthly }

enum Prio { low, mid, high }

const repeatNames = {
  Repeat.none: 'Takrorlanmaydi',
  Repeat.daily: 'Har kuni',
  Repeat.weekly: 'Har hafta',
  Repeat.monthly: 'Har oy',
};
const prioNames = {Prio.low: 'Past', Prio.mid: "O'rta", Prio.high: 'Yuqori'};
const prioColors = {
  Prio.low: Color(0xFF43A047),
  Prio.mid: Color(0xFFFB8C00),
  Prio.high: Color(0xFFE53935),
};
const categories = ['Ish', "O'qish", 'Shaxsiy', 'Boshqa'];
const months = [
  'yanvar', 'fevral', 'mart', 'aprel', 'may', 'iyun',
  'iyul', 'avgust', 'sentabr', 'oktabr', 'noyabr', 'dekabr'
];
const filterNames = ['Hammasi', 'Bugun', 'Ertaga', 'Bajarilmagan', 'Bajarilgan'];

String _2(int n) => n.toString().padLeft(2, '0');

int newId() => ((DateTime.now().millisecondsSinceEpoch ~/ 1000) - 1700000000) * 2;

DateTime _step(DateTime d, Repeat r) {
  switch (r) {
    case Repeat.daily:
      return DateTime(d.year, d.month, d.day + 1, d.hour, d.minute);
    case Repeat.weekly:
      return DateTime(d.year, d.month, d.day + 7, d.hour, d.minute);
    case Repeat.monthly:
      return DateTime(d.year, d.month + 1, d.day, d.hour, d.minute);
    case Repeat.none:
      return d;
  }
}

String fmtDue(DateTime d) {
  final now = DateTime.now();
  final t = '${_2(d.hour)}:${_2(d.minute)}';
  final a = DateTime(now.year, now.month, now.day);
  final b = DateTime(d.year, d.month, d.day);
  final diff = b.difference(a).inDays;
  if (diff == 0) return 'Bugun $t';
  if (diff == 1) return 'Ertaga $t';
  if (diff == -1) return 'Kecha $t';
  final y = d.year != now.year ? ' ${d.year}' : '';
  return '${d.day}-${months[d.month - 1]}$y $t';
}

class Task {
  Task({
    required this.id,
    required this.title,
    this.note = '',
    this.due,
    this.repeat = Repeat.none,
    this.prio = Prio.mid,
    this.category = 'Shaxsiy',
    this.done = false,
  });

  int id;
  String title;
  String note;
  DateTime? due;
  Repeat repeat;
  Prio prio;
  String category;
  bool done;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'note': note,
        'due': due?.millisecondsSinceEpoch,
        'repeat': repeat.index,
        'prio': prio.index,
        'category': category,
        'done': done,
      };

  factory Task.fromJson(Map<String, dynamic> j) => Task(
        id: j['id'] as int,
        title: j['title'] as String,
        note: (j['note'] as String?) ?? '',
        due: j['due'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(j['due'] as int),
        repeat: Repeat.values[(j['repeat'] as int?) ?? 0],
        prio: Prio.values[(j['prio'] as int?) ?? 1],
        category: (j['category'] as String?) ?? 'Shaxsiy',
        done: (j['done'] as bool?) ?? false,
      );

  /// Oddiy vazifa -> bajarildi. Takrorlanuvchi -> keyingi muddatga suriladi.
  void complete() {
    if (repeat == Repeat.none || due == null) {
      done = true;
      return;
    }
    final now = DateTime.now();
    var d = due!;
    do {
      d = _step(d, repeat);
    } while (!d.isAfter(now));
    due = d;
  }
}

// ======================= SAQLASH =======================

class Store {
  static const _key = 'tasks_v1';

  static Future<List<Task>> load() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final s = p.getString(_key);
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Task.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Task> tasks) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(tasks.map((t) => t.toJson()).toList()));
  }
}

// ======================= BILDIRISHNOMALAR =======================

final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();

const NotificationDetails _details = NotificationDetails(
  android: AndroidNotificationDetails(
    'vazifalar',
    'Vazifa eslatmalari',
    channelDescription: 'Vazifa vaqti kelganda eslatadi',
    importance: Importance.max,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
    actions: <AndroidNotificationAction>[
      AndroidNotificationAction('s10', '10 daqiqa'),
      AndroidNotificationAction('s60', '1 soat'),
      AndroidNotificationAction('done', 'Bajarildi'),
    ],
  ),
);

Future<void> setupTz() async {
  tzdata.initializeTimeZones();
  try {
    final name = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(name));
  } catch (_) {
    tz.setLocalLocation(tz.getLocation('Asia/Tashkent'));
  }
}

Future<void> initNotifications({bool background = false}) async {
  await setupTz();
  const init = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  );
  if (background) {
    await plugin.initialize(init);
  } else {
    await plugin.initialize(
      init,
      onDidReceiveNotificationResponse: onResponse,
      onDidReceiveBackgroundNotificationResponse: onBackgroundResponse,
    );
  }
}

Future<void> askPermissions() async {
  final a = plugin.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  if (a == null) return;
  await a.requestNotificationsPermission();
  final can = await a.canScheduleExactNotifications();
  if (can == false) {
    await a.requestExactAlarmsPermission();
  }
}

Future<void> _zoned(int id, String title, String body, tz.TZDateTime when,
    String payload, DateTimeComponents? match) async {
  Future<void> go(AndroidScheduleMode mode) => plugin.zonedSchedule(
        id,
        title,
        body,
        when,
        _details,
        androidScheduleMode: mode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: match,
        payload: payload,
      );
  try {
    await go(AndroidScheduleMode.exactAllowWhileIdle);
  } catch (_) {
    try {
      await go(AndroidScheduleMode.inexactAllowWhileIdle);
    } catch (_) {}
  }
}

Future<void> cancelTask(Task t) async {
  await plugin.cancel(t.id);
  await plugin.cancel(t.id + 1);
}

Future<void> scheduleTask(Task t) async {
  await cancelTask(t);
  if (t.done || t.due == null) return;
  final when = tz.TZDateTime.from(t.due!, tz.local);
  DateTimeComponents? match;
  switch (t.repeat) {
    case Repeat.none:
      if (!when.isAfter(tz.TZDateTime.now(tz.local))) return;
      break;
    case Repeat.daily:
      match = DateTimeComponents.time;
      break;
    case Repeat.weekly:
      match = DateTimeComponents.dayOfWeekAndTime;
      break;
    case Repeat.monthly:
      match = DateTimeComponents.dayOfMonthAndTime;
      break;
  }
  await _zoned(t.id, t.title, t.note.isEmpty ? 'Vazifa vaqti keldi' : t.note,
      when, t.id.toString(), match);
}

Future<void> snoozeTask(Task t, Duration d) async {
  final when = tz.TZDateTime.now(tz.local).add(d);
  await _zoned(t.id + 1, 'Eslatma: ${t.title}',
      t.note.isEmpty ? 'Qoldirilgan vazifa' : t.note, when, t.id.toString(), null);
}

void onResponse(NotificationResponse r) {
  handleAction(r);
}

@pragma('vm:entry-point')
void onBackgroundResponse(NotificationResponse r) {
  handleAction(r);
}

Future<void> handleAction(NotificationResponse r) async {
  final a = r.actionId;
  if (a == null || a.isEmpty) return; // oddiy bosish - ilova ochiladi
  final id = int.tryParse(r.payload ?? '');
  if (id == null) return;
  await initNotifications(background: true);
  final tasks = await Store.load();
  final i = tasks.indexWhere((t) => t.id == id);
  if (i < 0) return;
  final t = tasks[i];
  if (a == 'done') {
    t.complete();
    await Store.save(tasks);
    await scheduleTask(t);
  } else if (a == 's10') {
    await snoozeTask(t, const Duration(minutes: 10));
  } else if (a == 's60') {
    await snoozeTask(t, const Duration(hours: 1));
  }
}

// ======================= VIDJET =======================

Future<void> refreshWidget(List<Task> tasks) async {
  try {
    final now = DateTime.now();
    final endOfToday = DateTime(now.year, now.month, now.day + 1);
    final today = tasks
        .where((t) => !t.done && t.due != null && t.due!.isBefore(endOfToday))
        .toList()
      ..sort((a, b) => a.due!.compareTo(b.due!));
    final title = 'Bugungi vazifalar (${today.length})';
    final body = today.isEmpty
        ? "Bugun vazifa yo'q"
        : today
            .take(5)
            .map((t) => '• ${_2(t.due!.hour)}:${_2(t.due!.minute)} ${t.title}')
            .join('\n');
    await HomeWidget.saveWidgetData<String>('title', title);
    await HomeWidget.saveWidgetData<String>('body', body);
    await HomeWidget.updateWidget(androidName: 'TaskWidgetProvider');
  } catch (_) {}
}

// ======================= ILOVA =======================

const kPurple = Color(0xFF6C5CE7);
const kViolet = Color(0xFF8E54E9);
const kPink = Color(0xFFEC4899);

const prioGradients = {
  Prio.low: [Color(0xFF11998E), Color(0xFF38EF7D)],
  Prio.mid: [Color(0xFF6C5CE7), Color(0xFF8E54E9)],
  Prio.high: [Color(0xFFEB3349), Color(0xFFF45C43)],
};
const catIcons = {
  'Ish': Icons.work_outline_rounded,
  "O'qish": Icons.school_outlined,
  'Shaxsiy': Icons.person_outline_rounded,
  'Boshqa': Icons.label_outline_rounded,
};
const weekdays = [
  'Dushanba', 'Seshanba', 'Chorshanba', 'Payshanba', 'Juma', 'Shanba', 'Yakshanba'
];

bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color surfaceOf(BuildContext c) =>
    isDark(c) ? const Color(0xFF1B1C33) : Colors.white;
Color mutedOf(BuildContext c) =>
    isDark(c) ? Colors.white60 : const Color(0xFF6B6F8D);
Color inkOf(BuildContext c) =>
    isDark(c) ? Colors.white : const Color(0xFF1E1F3B);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  await initNotifications();
  final p = await SharedPreferences.getInstance();
  runApp(App(dark: p.getBool('dark') ?? false));
}

ThemeData _theme(Brightness b) {
  final dark = b == Brightness.dark;
  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: kPurple, brightness: b),
    scaffoldBackgroundColor:
        dark ? const Color(0xFF0F1020) : const Color(0xFFF5F3FF),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: dark ? const Color(0xFF23244A) : Colors.white,
    ),
  );
}

Route<T> fancyRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, a, __, child) {
        final c = CurvedAnimation(
            parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: c,
          child: SlideTransition(
            position:
                Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero)
                    .animate(c),
            child: child,
          ),
        );
      },
    );

class App extends StatefulWidget {
  const App({super.key, required this.dark});
  final bool dark;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  late bool dark = widget.dark;

  Future<void> _toggle() async {
    HapticFeedback.lightImpact();
    setState(() => dark = !dark);
    final p = await SharedPreferences.getInstance();
    await p.setBool('dark', dark);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vazifalar',
      debugShowCheckedModeBanner: false,
      locale: const Locale('uz'),
      supportedLocales: const [Locale('uz'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: const Duration(milliseconds: 500),
      themeAnimationCurve: Curves.easeInOut,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: HomePage(dark: dark, onToggleTheme: _toggle),
    );
  }
}

// ======================= ANIMATSIYA WIDGETLARI =======================

/// Pastdan/yondan silliq paydo bo'lish (ketma-ket kechikish bilan).
class Appear extends StatefulWidget {
  const Appear({
    super.key,
    required this.child,
    this.index = 0,
    this.dx = 0,
    this.dy = 0.12,
  });
  final Widget child;
  final int index;
  final double dx;
  final double dy;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  late final AnimationController c;
  late final Animation<double> a;

  @override
  void initState() {
    super.initState();
    final delay = math.min(widget.index, 8) * 60;
    final total = 450 + delay;
    c = AnimationController(vsync: this, duration: Duration(milliseconds: total));
    a = CurvedAnimation(
      parent: c,
      curve: Interval(delay / total, 1.0, curve: Curves.easeOutCubic),
    );
    c.forward();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: a,
      child: widget.child,
      builder: (_, child) {
        final v = a.value;
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: FractionalTranslation(
            translation: Offset(widget.dx * (1 - v), widget.dy * (1 - v)),
            child: child,
          ),
        );
      },
    );
  }
}

class FloatY extends StatefulWidget {
  const FloatY({super.key, required this.child});
  final Widget child;

  @override
  State<FloatY> createState() => _FloatYState();
}

class _FloatYState extends State<FloatY> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2200))
    ..repeat(reverse: true);

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      child: widget.child,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, -12 * Curves.easeInOut.transform(c.value)),
        child: child,
      ),
    );
  }
}

class PulseIcon extends StatefulWidget {
  const PulseIcon({super.key, required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  State<PulseIcon> createState() => _PulseIconState();
}

class _PulseIconState extends State<PulseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: Tween<double>(begin: 0.85, end: 1.25)
          .animate(CurvedAnimation(parent: c, curve: Curves.easeInOut)),
      child: Icon(widget.icon, size: 14, color: widget.color),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
    this.pulse = false,
  });
  final IconData icon;
  final String text;
  final Color color;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        pulse
            ? PulseIcon(icon: icon, color: color)
            : Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(text,
            style: TextStyle(
                fontSize: 12, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final sf = surfaceOf(context);
    final muted = mutedOf(context);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          gradient: LinearGradient(
              colors: selected ? const [kPurple, kViolet] : [sf, sf]),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: kPurple.withOpacity(selected ? 0.35 : 0.0),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: selected ? Colors.white : muted),
            const SizedBox(width: 6),
          ],
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 280),
            style: TextStyle(
              color: selected ? Colors.white : muted,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
            child: Text(label),
          ),
        ]),
      ),
    );
  }
}

class AnimCheck extends StatelessWidget {
  const AnimCheck({
    super.key,
    required this.checked,
    required this.color,
    required this.onTap,
  });
  final bool checked;
  final Color color;
  final void Function(Offset) onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final box = context.findRenderObject() as RenderBox;
        onTap(box.localToGlobal(box.size.center(Offset.zero)));
      },
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutBack,
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: checked ? color : Colors.transparent,
            border: Border.all(color: color, width: 2),
          ),
          child: AnimatedScale(
            scale: checked ? 1 : 0,
            duration: const Duration(milliseconds: 350),
            curve: Curves.elasticOut,
            child: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class GradFab extends StatefulWidget {
  const GradFab({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  State<GradFab> createState() => _GradFabState();
}

class _GradFabState extends State<GradFab> {
  bool down = false;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 800),
      curve: Curves.elasticOut,
      builder: (_, v, child) => Transform.scale(scale: v, child: child),
      child: GestureDetector(
        onTapDown: (_) => setState(() => down = true),
        onTapUp: (_) {
          setState(() => down = false);
          HapticFeedback.mediumImpact();
          widget.onTap();
        },
        onTapCancel: () => setState(() => down = false),
        child: AnimatedScale(
          scale: down ? 0.92 : 1,
          duration: const Duration(milliseconds: 120),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [kPurple, kPink]),
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: kPurple.withOpacity(0.5),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.add_rounded, color: Colors.white, size: 24),
              SizedBox(width: 8),
              Text('Yangi vazifa',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15)),
            ]),
          ),
        ),
      ),
    );
  }
}

class GradButton extends StatefulWidget {
  const GradButton({
    super.key,
    required this.label,
    required this.icon,
    required this.colors,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  State<GradButton> createState() => _GradButtonState();
}

class _GradButtonState extends State<GradButton> {
  bool down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => down = true),
      onTapUp: (_) {
        setState(() => down = false);
        HapticFeedback.mediumImpact();
        widget.onTap();
      },
      onTapCancel: () => setState(() => down = false),
      child: AnimatedScale(
        scale: down ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 500),
          height: 56,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: widget.colors),
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: widget.colors.last.withOpacity(0.4),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(widget.icon, color: Colors.white),
              const SizedBox(width: 8),
              Text(widget.label,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 16)),
            ]),
          ),
        ),
      ),
    );
  }
}

class RingPainter extends CustomPainter {
  RingPainter(this.v);
  final double v;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 8;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..color = Colors.white24,
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      2 * math.pi * v,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(RingPainter old) => old.v != v;
}

// ---- Konfetti ----

class _P {
  const _P({
    required this.angle,
    required this.speed,
    required this.size,
    required this.spin,
    required this.color,
  });
  final double angle;
  final double speed;
  final double size;
  final double spin;
  final Color color;
}

void burst(BuildContext context, Offset origin) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Burst(origin: origin, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class Burst extends StatefulWidget {
  const Burst({super.key, required this.origin, required this.onDone});
  final Offset origin;
  final VoidCallback onDone;

  @override
  State<Burst> createState() => _BurstState();
}

class _BurstState extends State<Burst> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1000));
  late final List<_P> ps;

  @override
  void initState() {
    super.initState();
    final r = math.Random();
    const colors = [
      kPurple, kViolet, kPink, Color(0xFFFFC107), Color(0xFF38EF7D), Color(0xFF29B6F6)
    ];
    ps = List.generate(
      28,
      (i) => _P(
        angle: r.nextDouble() * 2 * math.pi,
        speed: 90 + r.nextDouble() * 190,
        size: 4 + r.nextDouble() * 5,
        spin: r.nextDouble() * 6,
        color: colors[r.nextInt(colors.length)],
      ),
    );
    c.forward().whenComplete(widget.onDone);
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: c,
        builder: (_, __) => CustomPaint(
          size: Size.infinite,
          painter: BurstPainter(ps, c.value, widget.origin),
        ),
      ),
    );
  }
}

class BurstPainter extends CustomPainter {
  BurstPainter(this.ps, this.t, this.origin);
  final List<_P> ps;
  final double t;
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in ps) {
      final dx = math.cos(p.angle) * p.speed * t;
      final dy = math.sin(p.angle) * p.speed * t + 320 * t * t - 60 * t;
      final pos = origin + Offset(dx, dy);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.spin * t * 6);
      final paint = Paint()
        ..color = p.color.withOpacity((1 - t).clamp(0.0, 1.0));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset.zero, width: p.size * 1.6, height: p.size),
          const Radius.circular(2),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(BurstPainter old) => old.t != t;
}

// ======================= ASOSIY SAHIFA =======================

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.dark, required this.onToggleTheme});
  final bool dark;
  final VoidCallback onToggleTheme;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  List<Task> tasks = [];
  bool loaded = false;
  int filter = 0;
  String? cat;
  String q = '';
  bool searching = false;
  int gen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  Future<void> _init() async {
    tasks = await Store.load();
    if (mounted) setState(() => loaded = true);
    await askPermissions();
    for (final t in tasks) {
      await scheduleTask(t);
    }
    await refreshWidget(tasks);
  }

  Future<void> _reload() async {
    final l = await Store.load();
    if (mounted) setState(() => tasks = l);
    await refreshWidget(l);
  }

  Future<void> _commit() async {
    await Store.save(tasks);
    await refreshWidget(tasks);
    if (mounted) setState(() {});
  }

  List<Task> get _visible {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    bool sameDay(DateTime d, DateTime base) =>
        d.year == base.year && d.month == base.month && d.day == base.day;

    final l = tasks.where((t) {
      if (cat != null && t.category != cat) return false;
      if (q.isNotEmpty &&
          !(t.title.toLowerCase().contains(q) ||
              t.note.toLowerCase().contains(q))) {
        return false;
      }
      switch (filter) {
        case 1:
          return t.due != null && sameDay(t.due!, today);
        case 2:
          return t.due != null && sameDay(t.due!, tomorrow);
        case 3:
          return !t.done;
        case 4:
          return t.done;
        default:
          return true;
      }
    }).toList();

    l.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      if (a.due != null && b.due != null) {
        final c = a.due!.compareTo(b.due!);
        if (c != 0) return c;
      } else if (a.due != null) {
        return -1;
      } else if (b.due != null) {
        return 1;
      }
      return b.prio.index.compareTo(a.prio.index);
    });
    return l;
  }

  Future<void> _edit(Task? t) async {
    final r = await Navigator.of(context).push<Task>(
      fancyRoute<Task>(EditPage(task: t)),
    );
    if (r == null) return;
    final i = tasks.indexWhere((x) => x.id == r.id);
    setState(() {
      if (i >= 0) {
        tasks[i] = r;
      } else {
        tasks.add(r);
      }
    });
    await scheduleTask(r);
    await _commit();
  }

  Future<void> _toggle(Task t, Offset pos) async {
    if (t.done) {
      HapticFeedback.selectionClick();
      t.done = false;
    } else {
      HapticFeedback.mediumImpact();
      burst(context, pos);
      t.complete();
    }
    await scheduleTask(t);
    await _commit();
  }

  Future<void> _delete(Task t) async {
    final idx = tasks.indexWhere((x) => x.id == t.id);
    setState(() => tasks.removeWhere((x) => x.id == t.id));
    await cancelTask(t);
    await _commit();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: const Text("Vazifa o'chirildi"),
        action: SnackBarAction(
          label: 'Qaytarish',
          onPressed: () async {
            setState(() => tasks.insert(math.max(0, math.min(idx, tasks.length)), t));
            await scheduleTask(t);
            await _commit();
          },
        ),
      ));
  }

  Future<void> _snooze(Task t, Duration d, String label) async {
    await snoozeTask(t, d);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('$label dan keyin eslatiladi')));
  }

  // ---------- Sarlavha ----------

  Widget _bubble(double s, double o) => Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withOpacity(o),
        ),
      );

  Widget _stat(IconData i, String label, int n) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.18),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 15, color: Colors.white),
          const SizedBox(width: 6),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: Text('$n',
                key: ValueKey(n),
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 4),
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ]),
      );

  Widget _ring(double progress) => TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: progress),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (_, v, __) => SizedBox(
          width: 92,
          height: 92,
          child: Stack(alignment: Alignment.center, children: [
            CustomPaint(size: const Size(92, 92), painter: RingPainter(v)),
            Text('${(v * 100).round()}%',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800)),
          ]),
        ),
      );

  Widget _searchField() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.18),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          const Icon(Icons.search_rounded, color: Colors.white70),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              decoration: const InputDecoration(
                hintText: 'Vazifa qidirish...',
                hintStyle: TextStyle(color: Colors.white60),
                border: InputBorder.none,
              ),
              onChanged: (v) => setState(() => q = v.toLowerCase().trim()),
            ),
          ),
        ]),
      );

  Widget _header() {
    final now = DateTime.now();
    final total = tasks.length;
    final doneN = tasks.where((t) => t.done).length;
    final progress = total == 0 ? 0.0 : doneN / total;
    final todayN = tasks
        .where((t) =>
            !t.done &&
            t.due != null &&
            t.due!.year == now.year &&
            t.due!.month == now.month &&
            t.due!.day == now.day)
        .length;
    final lateN = tasks
        .where((t) =>
            !t.done &&
            t.repeat == Repeat.none &&
            t.due != null &&
            t.due!.isBefore(now))
        .length;
    final h = now.hour;
    final greet = h < 5
        ? 'Xayrli tun'
        : h < 12
            ? 'Xayrli tong'
            : h < 18
                ? 'Xayrli kun'
                : 'Xayrli kech';

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [kPurple, kViolet, kPink],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(36)),
      ),
      child: Stack(children: [
        Positioned(right: -40, top: -30, child: _bubble(170, 0.10)),
        Positioned(left: -50, bottom: -70, child: _bubble(190, 0.08)),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(greet,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600)),
                      Text(
                          '${weekdays[now.weekday - 1]}, ${now.day}-${months[now.month - 1]}',
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                      searching ? Icons.close_rounded : Icons.search_rounded,
                      color: Colors.white),
                  onPressed: () => setState(() {
                    searching = !searching;
                    if (!searching) q = '';
                  }),
                ),
                IconButton(
                  onPressed: widget.onToggleTheme,
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    transitionBuilder: (c, a) => RotationTransition(
                      turns: Tween<double>(begin: 0.75, end: 1.0).animate(a),
                      child: FadeTransition(opacity: a, child: c),
                    ),
                    child: Icon(
                      widget.dark
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      key: ValueKey(widget.dark),
                      color: Colors.white,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(children: [
                  _ring(progress),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Vazifalar',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5)),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          _stat(Icons.today_rounded, 'bugun', todayN),
                          _stat(Icons.warning_amber_rounded, 'kechikkan', lateN),
                          _stat(Icons.check_circle_outline_rounded, 'bajarilgan', doneN),
                        ]),
                      ],
                    ),
                  ),
                ]),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: searching
                    ? Padding(
                        padding: const EdgeInsets.only(top: 16, right: 12),
                        child: _searchField(),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _filters() => Column(children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            children: [
              for (var i = 0; i < filterNames.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: PillChip(
                    label: filterNames[i],
                    selected: filter == i,
                    onTap: () => setState(() {
                      filter = i;
                      gen++;
                    }),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            children: [
              for (final c in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: PillChip(
                    label: c,
                    icon: catIcons[c],
                    selected: cat == c,
                    onTap: () => setState(() {
                      cat = cat == c ? null : c;
                      gen++;
                    }),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ]);

  // ---------- Vazifa kartasi ----------

  PopupMenuItem<String> _mi(String v, IconData i, String t, {Color? c}) =>
      PopupMenuItem<String>(
        value: v,
        child: Row(children: [
          Icon(i, size: 20, color: c),
          const SizedBox(width: 12),
          Text(t, style: TextStyle(color: c)),
        ]),
      );

  Widget _card(Task t, int i) {
    final dark = isDark(context);
    final muted = mutedOf(context);
    final accent = dark ? const Color(0xFFB4A8FF) : kPurple;
    final overdue = !t.done &&
        t.due != null &&
        t.due!.isBefore(DateTime.now()) &&
        t.repeat == Repeat.none;
    final g = prioGradients[t.prio]!;

    final pills = <Widget>[];
    if (t.due != null) {
      pills.add(Pill(
        icon: Icons.schedule_rounded,
        text: fmtDue(t.due!),
        color: overdue ? const Color(0xFFE53935) : accent,
        pulse: overdue,
      ));
    }
    pills.add(Pill(
      icon: catIcons[t.category] ?? Icons.label_outline_rounded,
      text: t.category,
      color: muted,
    ));
    if (t.repeat != Repeat.none) {
      pills.add(Pill(
        icon: Icons.repeat_rounded,
        text: repeatNames[t.repeat]!,
        color: kPink,
      ));
    }

    return Appear(
      key: ValueKey('${t.id}-$gen'),
      index: i,
      dx: 0.08,
      dy: 0.0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Dismissible(
          key: ValueKey(t.id),
          direction: DismissDirection.endToStart,
          background: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFFEB3349), Color(0xFFF45C43)]),
              borderRadius: BorderRadius.circular(20),
            ),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            child: const Icon(Icons.delete_rounded, color: Colors.white),
          ),
          onDismissed: (_) => _delete(t),
          child: AnimatedOpacity(
            opacity: t.done ? 0.6 : 1,
            duration: const Duration(milliseconds: 300),
            child: Container(
              decoration: BoxDecoration(
                color: surfaceOf(context),
                borderRadius: BorderRadius.circular(20),
                border: dark ? Border.all(color: Colors.white10) : null,
                boxShadow: dark
                    ? const []
                    : [
                        BoxShadow(
                          color: kPurple.withOpacity(0.10),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _edit(t),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          width: 6,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: g,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Align(
                            alignment: Alignment.center,
                            child: AnimCheck(
                              checked: t.done,
                              color: g.first,
                              onTap: (pos) => _toggle(t, pos),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: 14, horizontal: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 250),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: t.done ? muted : inkOf(context),
                                    decoration: t.done
                                        ? TextDecoration.lineThrough
                                        : TextDecoration.none,
                                  ),
                                  child: Text(t.title),
                                ),
                                if (t.note.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      t.note,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13, color: muted),
                                    ),
                                  ),
                                const SizedBox(height: 8),
                                Wrap(spacing: 6, runSpacing: 6, children: pills),
                              ],
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          icon: Icon(Icons.more_vert_rounded, color: muted),
                          onSelected: (v) {
                            switch (v) {
                              case 'edit':
                                _edit(t);
                                break;
                              case 's10':
                                _snooze(t, const Duration(minutes: 10), '10 daqiqa');
                                break;
                              case 's60':
                                _snooze(t, const Duration(hours: 1), '1 soat');
                                break;
                              case 'del':
                                _delete(t);
                                break;
                            }
                          },
                          itemBuilder: (_) => [
                            _mi('edit', Icons.edit_rounded, 'Tahrirlash'),
                            _mi('s10', Icons.snooze_rounded, '10 daqiqaga qoldirish'),
                            _mi('s60', Icons.schedule_rounded, '1 soatga qoldirish'),
                            _mi('del', Icons.delete_rounded, "O'chirish",
                                c: const Color(0xFFE53935)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    final none = tasks.isEmpty;
    return Appear(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FloatY(
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [
                    kPurple.withOpacity(0.22),
                    kPink.withOpacity(0.22),
                  ]),
                ),
                child: Icon(
                  none ? Icons.task_alt_rounded : Icons.search_off_rounded,
                  size: 56,
                  color: kPurple,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              none ? "Hali vazifa yo'q" : 'Hech narsa topilmadi',
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w800, color: inkOf(context)),
            ),
            const SizedBox(height: 6),
            Text(
              none
                  ? "Pastdagi tugma bilan\nbirinchi vazifani qo'shing"
                  : "Filtr yoki qidiruvni o'zgartirib ko'ring",
              textAlign: TextAlign.center,
              style: TextStyle(color: mutedOf(context), height: 1.4),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _visible;
    return Scaffold(
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _header()),
          SliverToBoxAdapter(child: _filters()),
          if (!loaded)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (list.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: _empty())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (c, i) => _card(list[i], i),
                  childCount: list.length,
                  findChildIndexCallback: (Key k) {
                    final v = (k as ValueKey<String>).value;
                    final i = list.indexWhere((t) => '${t.id}-$gen' == v);
                    return i < 0 ? null : i;
                  },
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: GradFab(onTap: () => _edit(null)),
    );
  }
}

// ======================= TAHRIRLASH SAHIFASI =======================

class EditPage extends StatefulWidget {
  const EditPage({super.key, this.task});
  final Task? task;

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  late final TextEditingController title =
      TextEditingController(text: widget.task?.title ?? '');
  late final TextEditingController note =
      TextEditingController(text: widget.task?.note ?? '');
  late DateTime? due = widget.task?.due;
  late Repeat repeat = widget.task?.repeat ?? Repeat.none;
  late Prio prio = widget.task?.prio ?? Prio.mid;
  late String cat = widget.task?.category ?? 'Shaxsiy';

  @override
  void dispose() {
    title.dispose();
    note.dispose();
    super.dispose();
  }

  void _snack(String s) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);
    final init = due ?? now.add(const Duration(hours: 1));
    final d = await showDatePicker(
      context: context,
      initialDate: init.isBefore(startOfToday) ? now : init,
      firstDate: startOfToday,
      lastDate: DateTime(2100),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(init),
    );
    if (t == null) return;
    setState(() => due = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  void _setDue(DateTime d) {
    HapticFeedback.selectionClick();
    setState(() => due = d);
  }

  void _save() {
    final tt = title.text.trim();
    if (tt.isEmpty) {
      _snack('Vazifa nomini yozing');
      return;
    }
    if (repeat != Repeat.none && due == null) {
      _snack('Takrorlash uchun sana va vaqtni tanlang');
      return;
    }
    Navigator.of(context).pop(Task(
      id: widget.task?.id ?? newId(),
      title: tt,
      note: note.text.trim(),
      due: due,
      repeat: repeat,
      prio: prio,
      category: cat,
      done: widget.task?.done ?? false,
    ));
  }

  Widget _section(String label, Widget child, int i) => Appear(
        index: i,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: mutedOf(context),
                ),
              ),
            ),
            child,
          ]),
        ),
      );

  Widget _card(Widget child) => Container(
        decoration: BoxDecoration(
          color: surfaceOf(context),
          borderRadius: BorderRadius.circular(18),
          border: isDark(context) ? Border.all(color: Colors.white10) : null,
          boxShadow: isDark(context)
              ? const []
              : [
                  BoxShadow(
                    color: kPurple.withOpacity(0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 5),
                  ),
                ],
        ),
        child: child,
      );

  Widget _quick(String label, IconData icon, DateTime Function() when) =>
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: PillChip(
          label: label,
          icon: icon,
          selected: false,
          onTap: () => _setDue(when()),
        ),
      );

  Widget _prioButton(Prio p) {
    final sel = prio == p;
    final g = prioGradients[p]!;
    final sf = surfaceOf(context);
    return Expanded(
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => prio = p);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: sel ? g : [sf, sf]),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: g.last.withOpacity(sel ? 0.4 : 0.0),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(children: [
            AnimatedScale(
              scale: sel ? 1.2 : 1,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutBack,
              child: Icon(Icons.flag_rounded,
                  color: sel ? Colors.white : g.first, size: 22),
            ),
            const SizedBox(height: 4),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 300),
              style: TextStyle(
                color: sel ? Colors.white : mutedOf(context),
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
              child: Text(prioNames[p]!),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = prioGradients[prio]!;
    final now = DateTime.now();

    return Scaffold(
      body: Column(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: g,
            ),
            borderRadius:
                const BorderRadius.vertical(bottom: Radius.circular(32)),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 20, 22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded,
                        color: Colors.white, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Text(
                    widget.task == null ? 'Yangi vazifa' : 'Tahrirlash',
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.w600),
                  ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: TextField(
                    controller: title,
                    autofocus: widget.task == null,
                    minLines: 1,
                    maxLines: 2,
                    cursorColor: Colors.white,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800),
                    decoration: const InputDecoration(
                      hintText: 'Nima qilish kerak?',
                      hintStyle: TextStyle(
                          color: Colors.white54,
                          fontSize: 24,
                          fontWeight: FontWeight.w800),
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
            children: [
              _section(
                'ESLATMA VAQTI',
                Column(children: [
                  SizedBox(
                    height: 42,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _quick('1 soatdan keyin', Icons.timer_outlined,
                            () => DateTime.now().add(const Duration(hours: 1))),
                        _quick('Kechqurun', Icons.nights_stay_outlined, () {
                          final d = DateTime(now.year, now.month, now.day, 20, 0);
                          return d.isAfter(DateTime.now())
                              ? d
                              : DateTime(now.year, now.month, now.day + 1, 20, 0);
                        }),
                        _quick('Ertaga ertalab', Icons.wb_sunny_outlined,
                            () => DateTime(now.year, now.month, now.day + 1, 9, 0)),
                        _quick('Hafta oxiri', Icons.weekend_outlined, () {
                          var add = (6 - now.weekday) % 7;
                          final d =
                              DateTime(now.year, now.month, now.day + add, 10, 0);
                          if (!d.isAfter(DateTime.now())) {
                            add += 7;
                          }
                          return DateTime(now.year, now.month, now.day + add, 10, 0);
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: _pick,
                    child: _card(
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              gradient: LinearGradient(colors: g),
                            ),
                            child: const Icon(Icons.event_rounded,
                                color: Colors.white),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              transitionBuilder: (c, a) => FadeTransition(
                                opacity: a,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                          begin: const Offset(0, 0.3),
                                          end: Offset.zero)
                                      .animate(a),
                                  child: c,
                                ),
                              ),
                              child: Align(
                                key: ValueKey(due),
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  due == null
                                      ? 'Sana va vaqt tanlash'
                                      : fmtDue(due!),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: due == null
                                        ? mutedOf(context)
                                        : inkOf(context),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (due != null)
                            IconButton(
                              icon: Icon(Icons.close_rounded,
                                  color: mutedOf(context)),
                              onPressed: () => setState(() => due = null),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ]),
                0,
              ),
              _section(
                'IZOH',
                _card(
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: TextField(
                      controller: note,
                      minLines: 2,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: "Izoh qo'shish (ixtiyoriy)",
                        hintStyle: TextStyle(color: mutedOf(context)),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                1,
              ),
              _section(
                'MUHIMLIK',
                Row(children: [for (final p in Prio.values) _prioButton(p)]),
                2,
              ),
              _section(
                'TAKRORLASH',
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final r in Repeat.values)
                    PillChip(
                      label: repeatNames[r]!,
                      icon: r == Repeat.none
                          ? Icons.block_rounded
                          : Icons.repeat_rounded,
                      selected: repeat == r,
                      onTap: () => setState(() => repeat = r),
                    ),
                ]),
                3,
              ),
              _section(
                'KATEGORIYA',
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final c in categories)
                    PillChip(
                      label: c,
                      icon: catIcons[c],
                      selected: cat == c,
                      onTap: () => setState(() => cat = c),
                    ),
                ]),
                4,
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: GradButton(
              label: 'Saqlash',
              icon: Icons.check_rounded,
              colors: g,
              onTap: _save,
            ),
          ),
        ),
      ]),
    );
  }
}
