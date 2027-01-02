import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'rupee_font.dart';

const bg = Color(0xFFF6F2E4);
const cardC = Color(0xFFFFFDF6);
const ink = Color(0xFF1D2A20);
const mut = Color(0xFF75806F);
const grn = Color(0xFF14663F);
const deep = Color(0xFF0B4A2C);
const deep2 = Color(0xFF083D24);
const bright = Color(0xFF1FAA59);
const redC = Color(0xFFD92D20);
const lineC = Color(0xFFE2DBC2);
const chip = Color(0xFFE6F4E9);
const cream = Color(0xFFF7F4E9);

String money(num n) {
  final neg = n < 0;
  var s = n.abs().round().toString();
  if (s.length > 3) {
    final last3 = s.substring(s.length - 3);
    var rest = s.substring(0, s.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    s = '${parts.join(',')},$last3';
  }
  return '${neg ? '-' : ''}₹$s';
}

String todayStr() {
  final d = DateTime.now();
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String fmtDate() {
  const m = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  final d = DateTime.now();
  return '${d.day} ${m[d.month - 1]} ${d.year}';
}

String fmtTs(dynamic v) {
  if (v == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch((v as num).toInt());
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.day}/${d.month}/${d.year}, ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

int _lev(String a, String b) {
  var d = List<int>.generate(b.length + 1, (j) => j);
  for (var x = 1; x <= a.length; x++) {
    var pr = d[0];
    d[0] = x;
    for (var y = 1; y <= b.length; y++) {
      final tmp = d[y];
      d[y] = math.min(math.min(d[y] + 1, d[y - 1] + 1), pr + (a[x - 1] == b[y - 1] ? 0 : 1));
      pr = tmp;
    }
  }
  return d[b.length];
}

int fz(String q, String t) {
  q = q.trim().toLowerCase();
  t = t.toLowerCase();
  if (q.isEmpty) return 1;
  if (t.contains(q)) return 3;
  var i = 0;
  for (final c in t.split('')) {
    if (i < q.length && c == q[i]) i++;
  }
  if (i == q.length) return 2;
  final ok = t.split(RegExp(r'[^a-z0-9]+')).any((w) => w.isNotEmpty && _lev(q, w) <= (q.length > 5 ? 2 : 1));
  return ok ? 1 : 0;
}

List<T> fzList<T>(List<T> list, String q, String Function(T) fn) {
  final scored = list.map((x) => MapEntry(x, fz(q, fn(x)))).where((e) => e.value > 0).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return scored.map((e) => e.key).toList();
}

num nval(dynamic v) => v is num ? v : (num.tryParse('${v ?? ''}') ?? 0);
int ival(dynamic v) => nval(v).round();

void main() => runApp(const AmcApp());

class AmcApp extends StatelessWidget {
  const AmcApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AMC Ayzak Sweets',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(seedColor: grn, surface: cardC),
        fontFamily: 'Roboto',
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  Map<String, dynamic> db = {};
  bool loaded = false;
  String pinMode = 'unlock'; // '' hidden, 'unlock' every open (fixed PIN)
  int pinShake = 0;
  String pinBuf = '';
  String pinFirst = '';
  String pinErr = '';
  int page = 0; // 0 home 1 credits 2 shops 3 stock 4 bills
  bool billing = false;
  final List<String> hist = [];
  String curKey() => billing ? 'billing' : const ['home', 'credits', 'shops', 'stock', 'bills'][page];
  void applyKey(String k) {
    if (k == 'billing') {
      billing = true;
    } else {
      billing = false;
      page = const ['home', 'credits', 'shops', 'stock', 'bills'].indexOf(k);
    }
    selShop = null;
  }

  void goKey(String k) {
    if (curKey() != k) hist.add(curKey());
    setState(() => applyKey(k));
  }

  bool kbFirst() {
    final kbOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    if (kbOpen) {
      FocusManager.instance.primaryFocus?.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      setState(() { billPickOpen = false; oldPickOpen = false; });
      return true;
    }
    if (billPickOpen || oldPickOpen || purListOpen) {
      setState(() { billPickOpen = false; oldPickOpen = false; purListOpen = false; });
      return true;
    }
    return false;
  }
  void backPage() {
    if (kbFirst()) return;
    hist.clear();
    setState(() => applyKey('home'));
  }
  dynamic selShop;
  bool selFromCredits = false;
  bool saleOpen = false;

  // toast
  String? toastText;
  bool toastRed = false;
  Timer? toastTimer;
  Timer? syncTimer;

  // billing
  dynamic billShopId;
  final Map<String, int> billItems = {};
  String billPay = 'Cash';
  final rateC = TextEditingController();
  final paidC = TextEditingController();
  final billShopSearchC = TextEditingController();
  final billDateC = TextEditingController(text: todayStr());
  bool billPickOpen = false;
  final Map<String, TextEditingController> qtyC = {};

  // credits
  bool oldOpen = false;
  dynamic oldShopId;
  final oldSearchC = TextEditingController();
  bool oldPickOpen = false;
  final oldDateC = TextEditingController(text: todayStr());
  final oldAmtC = TextEditingController();
  final oldBalC = TextEditingController();
  final oldNoteC = TextEditingController();
  final creditsSearchC = TextEditingController();

  // shops
  bool addShopOpen = false;
  final sNameC = TextEditingController();
  final sPlaceC = TextEditingController();
  final sPhoneC = TextEditingController();
  final shopsSearchC = TextEditingController();
  bool editOpen = false;
  final eNameC = TextEditingController();
  final ePlaceC = TextEditingController();
  final ePhoneC = TextEditingController();
  final collectC = TextEditingController();

  // stock
  bool purOpen = false;
  bool purBillsOpen = false;
  String purName = 'Bava';
  dynamic purItemId;
  final purSearchC = TextEditingController();
  bool purListOpen = false;
  final purQtyC = TextEditingController();
  final purPriceC = TextEditingController();
  bool newStockOpen = false;
  final newStockC = TextEditingController();
  final stockSearchC = TextEditingController();
  final purBillsSearchC = TextEditingController();

  // bills
  final billsSearchC = TextEditingController();

  List<dynamic> get products => (db['products'] as List?) ?? [];
  List<dynamic> get shops => (db['shops'] as List?) ?? [];
  List<dynamic> get sales => (db['sales'] as List?) ?? [];
  List<dynamic> get payments => (db['payments'] as List?) ?? [];
  List<dynamic> get purchases => (db['purchases'] as List?) ?? [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Map<String, dynamic> defaultDb() => {
        'products': ['Boost 5kg Jar','Boost 3kg Kit','Horlicks 5kg Jar','Horlicks 3kg Kit','Mint 5kg Jar','Mint 3kg Kit']
            .asMap()
            .entries
            .map((e) => {'id': e.key + 1, 'name': e.value, 'price': 0, 'stock': 0})
            .toList(),
        'shops': [],
        'sales': [],
        'payments': [],
      };

  void seed() {
    db['deletedShops'] = db['deletedShops'] ?? [];
    db['purchases'] = db['purchases'] ?? [];
    db['payments'] = db['payments'] ?? [];
    final deleted = (db['deletedShops'] as List).map((e) => '$e'.toLowerCase()).toSet();
    for (final n in seedShops) {
      if (!deleted.contains(n.toLowerCase()) &&
          !shops.any((x) => '${x['name']}'.toLowerCase() == n.toLowerCase())) {
        shops.add({'id': DateTime.now().millisecondsSinceEpoch + math.Random().nextDouble(), 'name': n, 'place': '', 'phone': ''});
      }
    }
    for (final n in ['Boost Biscuit','Horlicks Biscuit','Mint Biscuit','Kadala Biscuit','Anarkali']) {
      if (!products.any((x) => '${x['name']}'.toLowerCase() == n.toLowerCase())) {
        products.add({'id': DateTime.now().millisecondsSinceEpoch + math.Random().nextDouble(), 'name': n, 'price': 0, 'stock': 0, 'stockBava': 0, 'stockRahamath': 0});
      }
    }
    for (final p in products) {
      splitStock(p);
    }
  }

  void splitStock(dynamic p) {
    if (p['stockBava'] == null && p['stockRahamath'] == null) {
      p['stockBava'] = p['stock'] ?? 0;
      p['stockRahamath'] = 0;
    }
    p['stockBava'] = p['stockBava'] ?? 0;
    p['stockRahamath'] = p['stockRahamath'] ?? 0;
    p['stock'] = nval(p['stockBava']) + nval(p['stockRahamath']);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('amc_v1');
    db = raw != null ? (jsonDecode(raw) as Map<String, dynamic>) : defaultDb();
    if ((prefs.getInt('amc_pin_until') ?? 0) > DateTime.now().millisecondsSinceEpoch) pinMode = '';
    seed();
    if (mounted) setState(() => loaded = true);
    await pullSync();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('amc_v1', jsonEncode(db));
  }

  void showToast(String text, {bool red = false, int ms = 1000}) {
    toastTimer?.cancel();
    setState(() {
      toastText = text;
      toastRed = red;
    });
    toastTimer = Timer(Duration(milliseconds: ms), () {
      if (mounted) setState(() => toastText = null);
    });
  }

  void save({bool toast = true}) {
    db['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    _persist();
    pushSync();
    if (toast) showToast('✓\nSaved');
  }

  void pushSync() {
    syncTimer?.cancel();
    syncTimer = Timer(const Duration(milliseconds: 800), () async {
      try {
        final r = await http
            .post(Uri.parse(syncUrl),
                headers: {'Content-Type': 'text/plain'},
                body: jsonEncode({'token': syncToken, 'data': db}))
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200 || r.statusCode == 302) {
          db['lastSync'] = DateTime.now().millisecondsSinceEpoch;
          _persist();
          if (mounted) setState(() {});
        }
      } catch (_) {}
    });
  }

  Future<void> pullSync() async {
    try {
      final r = await http
          .get(Uri.parse('$syncUrl?token=$syncToken'))
          .timeout(const Duration(seconds: 20));
      final remote = jsonDecode(r.body);
      if (remote is Map<String, dynamic> &&
          remote['products'] != null &&
          nval(remote['updatedAt']) > nval(db['updatedAt'])) {
        db = remote;
        seed();
        await _persist();
        if (mounted) setState(() {});
      } else if (shops.isNotEmpty || sales.isNotEmpty) {
        pushSync();
      }
    } catch (_) {}
  }


  String pinHash(String pin) {
    var h1 = 5381, h2 = 52711;
    final str = 'amc-pin-salt:$pin';
    for (var r = 0; r < 10000; r++) {
      for (final c in str.codeUnits) {
        h1 = (((h1 * 33) ^ c) & 0xffffffff);
        h2 = ((h2 * 31) + c) & 0xffffffff;
      }
    }
    return '${h1.toRadixString(16)}-${h2.toRadixString(16)}';
  }

  String get pinMsg => 'Enter PIN';

  void pinShow(String mode) => setState(() {
        pinMode = mode;
        pinBuf = '';
        pinErr = '';
      });

  void pinFail(String msg) => setState(() {
        pinErr = msg;
        pinBuf = '';
        pinShake++;
      });

  Future<void> pinKey(String k) async {
    if (k == '⌫') {
      if (pinBuf.isNotEmpty) setState(() => pinBuf = pinBuf.substring(0, pinBuf.length - 1));
      return;
    }
    if (pinBuf.length >= 4) return;
    setState(() => pinBuf += k);
    if (pinBuf.length < 4) return;
    final pin = pinBuf;
    if (pinHash(pin) == '1bbb3905-609b3be7') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('amc_pin_until', DateTime.now().millisecondsSinceEpoch + 7 * 24 * 60 * 60 * 1000);
      setState(() { pinMode = ''; pinBuf = ''; pinFirst = ''; pinErr = ''; });
    } else {
      pinFail('Wrong PIN');
    }
  }

  Widget pinOverlay() {
    const keys = ['1','2','3','4','5','6','7','8','9','','0','⌫'];
    return Positioned.fill(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF0E5A35), deep, Color(0xFF062E1C)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Image.asset('assets/logo-c.png', width: 84, height: 88),
                const Text('AMC', style: TextStyle(color: cream, fontSize: 38, fontWeight: FontWeight.w900)),
                const Text('Ayzak Sweets', style: TextStyle(color: Color(0xFFCFE6D4), fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 26),
                Text(pinMsg, textAlign: TextAlign.center, style: const TextStyle(color: cream, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                TweenAnimationBuilder<double>(
                  key: ValueKey(pinShake),
                  tween: Tween(begin: pinShake == 0 ? 0 : -10, end: 0),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.elasticOut,
                  builder: (_, dx, child) => Transform.translate(offset: Offset(dx, 0), child: child),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < 4; i++)
                    Container(
                      width: 18, height: 18,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < pinBuf.length ? Colors.white : Colors.transparent,
                        border: Border.all(color: const Color(0xFFCFE6D4), width: 2.5),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 8),
                SizedBox(height: 22, child: Text(pinErr, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB4A8), fontWeight: FontWeight.w800))),
                const SizedBox(height: 10),
                SizedBox(
                  width: 76 * 3 + 28,
                  child: GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    children: [
                      for (final k in keys)
                        k.isEmpty
                            ? const SizedBox()
                            : ElevatedButton(
                                onPressed: () => pinKey(k),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white.withOpacity(0.13),
                                  foregroundColor: Colors.white,
                                  shape: const CircleBorder(),
                                  padding: EdgeInsets.zero,
                                  textStyle: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                                ),
                                child: Text(k),
                              ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Text('Forgot PIN? Ask Kaif',
                    textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFA9CBB2), fontSize: 13, height: 1.5)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  // ---------- derived ----------
  dynamic shopById(dynamic id) {
    for (final s in shops) {
      if ('${s['id']}' == '$id') return s;
    }
    return null;
  }

  num balance(dynamic id) =>
      sales.where((s) => '${s['shopId']}' == '$id').fold<num>(0, (a, s) => a + nval(s['total']) - nval(s['paid'])) -
      payments.where((p) => '${p['shopId']}' == '$id').fold<num>(0, (a, p) => a + nval(p['amount']));

  List<dynamic> creditors() {
    final list = shops.map((s) => {...s, 'bal': balance(s['id'])}).where((s) => nval(s['bal']) > 0).toList()
      ..sort((a, b) => nval(b['bal']).compareTo(nval(a['bal'])));
    return list;
  }

  int mixedProfit() {
    final avg = <String, List<num>>{};
    for (final x in purchases) {
      final a = avg.putIfAbsent('${x['productId']}', () => [0, 0]);
      a[0] += nval(x['qty']);
      a[1] += nval(x['qty']) * nval(x['price']);
    }
    num total = 0;
    for (final s in sales.where((s) => s['old'] != true)) {
      for (final i in (s['items'] as List? ?? [])) {
        final a = avg['${i['id']}'];
        final cost = (a != null && a[0] != 0) ? a[1] / a[0] : 0;
        total += nval(i['qty']) * (nval(i['price']) - cost);
      }
    }
    return math.max(0, total).round();
  }

  num lastPurPrice(String name, dynamic pid) {
    final l = purchases.reversed.toList();
    for (final x in l) {
      if ((x['name'] ?? 'Bava') == name && '${x['productId']}' == '$pid' && nval(x['price']) > 0) {
        return nval(x['price']);
      }
    }
    for (final x in l) {
      if ('${x['productId']}' == '$pid' && nval(x['price']) > 0) return nval(x['price']);
    }
    return 0;
  }

  // ---------- dialogs ----------
  void say(String msg) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: grn,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(backgroundColor: Colors.white),
              child: const Text('Close', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800))),
        ],
      ),
    );
  }

  void askDel(String msg, VoidCallback fn, {String yes = 'Delete'}) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: grn,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(backgroundColor: Colors.white),
              child: const Text('Cancel', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800))),
          TextButton(
              onPressed: () {
                Navigator.pop(context);
                fn();
              },
              style: TextButton.styleFrom(backgroundColor: Colors.white),
              child: Text(yes, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800))),
        ],
      ),
    );
  }

  Future<void> snap() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('amc_undo', jsonEncode(db));
  }

  void showUndo() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Deleted'),
        duration: const Duration(seconds: 8),
        backgroundColor: const Color(0xFF111111),
        action: SnackBarAction(
          label: 'Undo delete',
          textColor: Colors.white,
          onPressed: () async {
            final prefs = await SharedPreferences.getInstance();
            final u = prefs.getString('amc_undo');
            if (u != null) {
              setState(() {
                db = jsonDecode(u) as Map<String, dynamic>;
                seed();
              });
              save(toast: false);
            }
          },
        ),
      ),
    );
  }

  void checkNumber(String phone) {
    var dg = phone.replaceAll(RegExp(r'\D'), '');
    if (dg.length == 12 && dg.startsWith('91')) dg = dg.substring(2);
    if (dg.length != 10) {
      Timer(const Duration(milliseconds: 1050), () {
        if (mounted) showToast('!\nCheck number', red: true, ms: 1500);
      });
    }
  }

  // ---------- shared widgets ----------
  Widget card(Widget child, {EdgeInsets? padding}) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: padding ?? const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardC,
          border: Border.all(color: lineC, width: 1.5),
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [BoxShadow(color: Color(0x1A144604), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: child,
      );

  Widget btn(String label, VoidCallback? onTap, {bool dark = false, Color? color, Color? fg}) => SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: onTap,
          style: ElevatedButton.styleFrom(
            backgroundColor: color ?? (dark ? deep : const Color(0xFF159A4C)),
            foregroundColor: fg ?? Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 15),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          child: Text(label),
        ),
      );

  // first tap keyboard open, second tap keyboard close (like web)
  final Map<Object, FocusNode> _kbFocus = {};
  final Map<Object, bool> _kbWas = {};
  final Map<Object, int> _kbSuppressUntil = {};
  FocusNode kbNode(Object key) => _kbFocus.putIfAbsent(key, () {
        final node = FocusNode();
        node.addListener(() {
          // TextField tap handling re-requests focus after onTap; if this
          // focus gain is from the second (closing) tap, drop it again.
          if (node.hasFocus &&
              DateTime.now().millisecondsSinceEpoch < (_kbSuppressUntil[key] ?? 0)) {
            node.unfocus();
            SystemChannels.textInput.invokeMethod('TextInput.hide');
          }
        });
        return node;
      });
  Widget kbWrap(Object key, Widget child) =>
      Listener(onPointerDown: (_) => _kbWas[key] = kbNode(key).hasFocus, child: child);
  void kbTap(Object key) {
    if (_kbWas[key] == true) {
      _kbWas[key] = false;
      _kbSuppressUntil[key] = DateTime.now().millisecondsSinceEpoch + 600;
      kbNode(key).unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        kbNode(key).unfocus();
        SystemChannels.textInput.invokeMethod('TextInput.hide');
      });
    }
  }

  Widget field(TextEditingController c, String hint,
      {TextInputType? kb, ValueChanged<String>? onChanged, VoidCallback? onTap, bool readOnly = false, bool toggle = true}) {
    final tf = TextField(
      controller: c,
      focusNode: toggle ? kbNode(c) : null,
      keyboardType: kb,
      onChanged: onChanged,
      onTap: toggle
          ? () {
              onTap?.call();
              kbTap(c);
            }
          : onTap,
      readOnly: readOnly,
      style: const TextStyle(fontWeight: FontWeight.w600, color: ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: mut),
        filled: true,
        fillColor: cardC,
        contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: lineC, width: 1.5)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: lineC, width: 1.5)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: bright, width: 1.5)),
      ),
    );
    return toggle ? kbWrap(c, tf) : tf;
  }

  // calendar date picker (web date field pole)
  Widget dateField(TextEditingController c) {
    return GestureDetector(
      onTap: () async {
        final cur = DateTime.tryParse(c.text.trim()) ?? DateTime.now();
        final picked = await showDatePicker(
            context: context, initialDate: cur, firstDate: DateTime(2020), lastDate: DateTime(2100));
        if (picked != null) {
          setState(() => c.text =
              '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
        }
      },
      child: AbsorbPointer(child: field(c, 'YYYY-MM-DD', toggle: false)),
    );
  }

  Widget label(String t) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 7),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700, color: mut, fontSize: 14.5)),
      );

  // tick space reserved so font does not move
  Widget tickLabel(String t, bool selected, Color fg) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(opacity: selected ? 1 : 0, child: Text('✓ ', style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: 17))),
          Text(t, style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: 17)),
        ],
      );

  Widget shopRow(dynamic s, {bool tappable = true, bool fromCredits = false}) {
    final bal = s['bal'] != null ? nval(s['bal']) : balance(s['id']);
    final row = Container(
      margin: const EdgeInsets.only(bottom: 11),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: cardC,
        border: Border.all(color: lineC, width: 1.5),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x1A144604), blurRadius: 16, offset: Offset(0, 5))],
      ),
      child: Row(children: [
        CircleAvatar(
          radius: 23,
          backgroundColor: grn,
          child: Text(('${s['name']}'.isEmpty ? '?' : '${s['name']}'[0]).toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 19)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ink)),
            if ('${s['place'] ?? ''}'.isNotEmpty) Text('${s['place']}', style: const TextStyle(color: mut)),
          ]),
        ),
        Text(money(bal), style: const TextStyle(color: redC, fontWeight: FontWeight.w900, fontSize: 18)),
      ]),
    );
    if (!tappable) return row;
    return GestureDetector(
      onTap: () => setState(() {
        selShop = s['id'];
        selFromCredits = fromCredits;
        editOpen = false;
        collectC.clear();
      }),
      child: row,
    );
  }

  Widget shopPicker(String query, void Function(dynamic) onPick) {
    final list = fzList(shops, query, (s) => '${s['name']} ${s['place'] ?? ''}');
    return Container(
      margin: const EdgeInsets.only(top: 7),
      decoration: BoxDecoration(
        color: cardC,
        border: Border.all(color: lineC, width: 1.5),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        children: list
            .map((s) => ListTile(
                  dense: true,
                  title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
                  subtitle: '${s['place'] ?? ''}'.isEmpty ? null : Text('${s['place']}'),
                  onTap: () => onPick(s),
                ))
            .toList(),
      ),
    );
  }

  // ---------- Home ----------
  Widget homePage() {
    final ts = sales.where((s) => s['date'] == todayStr() && s['old'] != true).fold<num>(0, (a, s) => a + nval(s['total']));
    final coll = sales.where((s) => s['date'] == todayStr() && s['old'] != true).fold<num>(0, (a, s) => a + nval(s['paid'])) +
        payments.where((p) => p['date'] == todayStr()).fold<num>(0, (a, p) => a + nval(p['amount']));
    final cash = sales
        .where((s) => s['date'] == todayStr() && s['old'] != true && (s['payMethod'] == 'Cash' || s['payMethod'] == 'Cash sale'))
        .fold<num>(0, (a, s) => a + nval(s['paid']));
    final gpay = sales
        .where((s) => s['date'] == todayStr() && s['old'] != true && s['payMethod'] == 'GPay')
        .fold<num>(0, (a, s) => a + nval(s['paid']));
    final cr = creditors();
    final bal = cr.fold<num>(0, (a, s) => a + nval(s['bal']));
    final stock = products.fold<num>(0, (a, p) => a + nval(p['stock']));
    return LayoutBuilder(builder: (context, cons) => ListView(padding: const EdgeInsets.fromLTRB(16, 18, 16, 24), children: [
      Stack(clipBehavior: Clip.none, children: [
        Column(children: [
      SizedBox(
        height: 160,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => saleOpen = !saleOpen),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                height: 160,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: saleOpen ? const Color(0xFF0D5533) : null,
                  gradient: saleOpen ? null : const LinearGradient(colors: [Color(0xFF0E5A35), deep2], begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: saleOpen ? const BorderRadius.vertical(top: Radius.circular(24)) : BorderRadius.circular(24),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [
                    Icon(Icons.payments_outlined, color: cream, size: 20),
                    SizedBox(width: 8),
                    Text("Today's Sale", style: TextStyle(color: cream, fontWeight: FontWeight.w700, fontSize: 16)),
                  ]),
                  const SizedBox(height: 10),
                  Text(money(ts), style: const TextStyle(color: cream, fontSize: 32, fontWeight: FontWeight.w900)),
                  const Spacer(),
                  Text('Collected ${money(coll)}', style: const TextStyle(color: Color(0xFFBCDCC4), fontWeight: FontWeight.w600)),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            height: 160,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: cardC, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(24)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.account_balance_wallet_outlined, color: grn, size: 20),
                SizedBox(width: 8),
                Expanded(child: Text('Balance to Collect', style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 16))),
              ]),
              const SizedBox(height: 10),
              Text(money(bal), style: const TextStyle(color: redC, fontSize: 32, fontWeight: FontWeight.w900)),
              const Spacer(),
              Text('${cr.length} shop${cr.length == 1 ? '' : 's'} to collect', style: const TextStyle(color: mut, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: SizedBox(
            height: 86,
            child: ElevatedButton(
              onPressed: () {
                billPay = 'Cash';
                goKey('billing');
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF159A4C),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                  textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              child: const Text('Billing'),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 86,
            child: ElevatedButton(
              onPressed: () => goKey('stock'),
              style: ElevatedButton.styleFrom(
                  backgroundColor: deep,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Text('Stock', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                Text('${ival(stock)} items', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      ]),
      const Padding(
        padding: EdgeInsets.fromLTRB(2, 20, 2, 12),
        child: Text('Creditors', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: ink)),
      ),
      if (cr.isEmpty) const Text('No creditors', style: TextStyle(color: mut)),
      ...cr.map((s) => shopRow(s, tappable: false)),
        ]),
        if (saleOpen)
          Positioned(
            left: 0,
            top: 149.5,
            width: (cons.maxWidth - 44) / 2,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              decoration: const BoxDecoration(
                color: Color(0xFF0D5533),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                boxShadow: [BoxShadow(color: Color(0x59000000), blurRadius: 30, offset: Offset(0, 18))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Cash ${money(cash)}', style: const TextStyle(color: cream, fontWeight: FontWeight.w800, fontSize: 15, height: 1.7)),
                Text('GPay ${money(gpay)}', style: const TextStyle(color: cream, fontWeight: FontWeight.w800, fontSize: 15, height: 1.7)),
              ]),
            ),
          ),
      ]),
    ]));
  }

  // ---------- Billing ----------
  num prevRate(dynamic shopId) {
    for (final b in sales.reversed) {
      if ('${b['shopId']}' != '$shopId') continue;
      final items = (b['items'] as List?) ?? [];
      if (items.isEmpty) continue;
      final pr = nval(items.first['price']);
      return items.every((i) => nval(i['price']) == pr) ? pr : 0;
    }
    return 0;
  }

  num billTotal() {
    final rate = nval(rateC.text);
    num t = 0;
    for (final p in products) {
      t += (billItems['${p['id']}'] ?? 0) * (rate > 0 ? rate : nval(p['price']));
    }
    return t;
  }

  Widget payBtn(String name, Color selBg, Color selFg) {
    final sel = billPay == name;
    return ElevatedButton(
      onPressed: () => setState(() => billPay = name),
      style: ElevatedButton.styleFrom(
        backgroundColor: sel ? selBg : (name == 'Credit' ? const Color(0xFF881337) : const Color(0xFF1D2922)),
        foregroundColor: sel ? selFg : Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      child: tickLabel(name, sel, sel ? selFg : Colors.white),
    );
  }

  Widget billingPage() {
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('New Bill', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: ink))),
          SizedBox(
            width: 110,
            child: field(rateC, 'Rate ₹', kb: TextInputType.number, onChanged: (_) => setState(() {})),
          ),
        ]),
        label('Select shop'),
        field(billShopSearchC, 'Search shop…',
            onTap: () => setState(() => billPickOpen = !billPickOpen),
            onChanged: (_) => setState(() => billPickOpen = true)),
        if (billPickOpen)
          shopPicker(billShopSearchC.text, (s) {
            setState(() {
              billShopId = s['id'];
              final pr = prevRate(s['id']);
              rateC.text = pr > 0 ? (pr == pr.round() ? '${pr.round()}' : '$pr') : '';
              billShopSearchC.text = '${s['name']}';
              billPickOpen = false;
            });
          }),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: payBtn('Cash', grn, Colors.black)),
          const SizedBox(width: 10),
          Expanded(child: payBtn('GPay', grn, Colors.black)),
        ]),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: payBtn('Credit', const Color(0xFFE11D48), Colors.white)),
        label('Bill date'),
        dateField(billDateC),
        const SizedBox(height: 8),
        ...products.map((p) {
          splitStock(p);
          final key = '${p['id']}';
          qtyC.putIfAbsent(key, () => TextEditingController());
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5, color: ink)),
                  Text('${money(nval(rateC.text) > 0 ? nval(rateC.text) : nval(p['price']))} · Stock ${ival(p['stock'])}',
                      style: const TextStyle(color: mut, fontSize: 13.5)),
                ]),
              ),
              SizedBox(
                width: 88,
                child: kbWrap(
                    qtyC[key]!,
                    TextField(
                  controller: qtyC[key],
                  focusNode: kbNode(qtyC[key]!),
                  onTap: () => kbTap(qtyC[key]!),
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w900, color: ink),
                  decoration: InputDecoration(
                    hintText: 'Qty',
                    filled: true,
                    fillColor: cardC,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: lineC, width: 1.5)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: lineC, width: 1.5)),
                  ),
                  onChanged: (v) {
                    final max = ival(p['stock']);
                    var q = math.max(0, int.tryParse(v) ?? 0);
                    if (q > max) {
                      showToast('!\nNo stock', red: true);
                      q = max;
                      qtyC[key]!.text = q == 0 ? '' : '$q';
                      qtyC[key]!.selection = TextSelection.collapsed(offset: qtyC[key]!.text.length);
                    }
                    setState(() => billItems[key] = q);
                  },
                    )),
              ),
            ]),
          );
        }),
        const Divider(color: lineC),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Total', style: TextStyle(color: mut, fontWeight: FontWeight.w700)),
          Text(money(billTotal()), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: ink)),
        ]),
        label('Paid (₹)'),
        field(paidC, '', kb: TextInputType.number),
        const SizedBox(height: 16),
        btn('Save Bill', () {
          final total = billTotal();
          if (billShopId == null) return say('Select a shop');
          if (total == 0) return say('Add items');
          final rate = nval(rateC.text);
          final items = products
              .where((p) => (billItems['${p['id']}'] ?? 0) > 0)
              .map((p) => {
                    'id': p['id'],
                    'name': p['name'],
                    'qty': billItems['${p['id']}'],
                    'price': rate > 0 ? rate : nval(p['price']),
                  })
              .toList();
          for (final i in items) {
            final p = products.firstWhere((x) => '${x['id']}' == '${i['id']}');
            splitStock(p);
            var d = ival(i['qty']);
            final take = math.min(ival(p['stockBava']), d);
            p['stockBava'] = ival(p['stockBava']) - take;
            d -= take;
            p['stockRahamath'] = ival(p['stockRahamath']) - d;
            splitStock(p);
          }
          sales.add({
            'id': DateTime.now().millisecondsSinceEpoch,
            'shopId': billShopId,
            'date': billDateC.text.trim().isEmpty ? todayStr() : billDateC.text.trim(),
            'total': total,
            'paid': nval(paidC.text),
            'items': items,
            'payMethod': billPay,
          });
          setState(() {
            billShopId = null;
            billItems.clear();
            billPay = 'Cash';
            billing = false;
            page = 0;
            hist.clear();
            rateC.clear();
            paidC.clear();
            billShopSearchC.clear();
            billDateC.text = todayStr();
            for (final c in qtyC.values) {
              c.clear();
            }
          });
          save();
        }),
      ])),
    ]);
  }

  // ---------- Credits ----------
  Widget creditsPage() {
    final cr = fzList(creditors(), creditsSearchC.text, (s) => '${s['name']} ${s['place'] ?? ''} ${s['bal']}');
    final total = creditors().fold<num>(0, (a, s) => a + nval(s['bal']));
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      card(
        Column(children: [
          GestureDetector(
            onTap: () => setState(() => oldOpen = !oldOpen),
            child: const Text('+ Add Old Bill / Credit',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: ink)),
          ),
          if (oldOpen) ...[
            label('Select shop'),
            field(oldSearchC, 'Search shop…',
                onTap: () => setState(() => oldPickOpen = !oldPickOpen),
                onChanged: (_) => setState(() => oldPickOpen = true)),
            if (oldPickOpen)
              shopPicker(oldSearchC.text, (s) {
                setState(() {
                  oldShopId = s['id'];
                  oldSearchC.text = '${s['name']}';
                  oldPickOpen = false;
                });
              }),
            label('Bill date'),
            dateField(oldDateC),
            label('Amount (₹)'),
            field(oldAmtC, '', kb: TextInputType.number),
            label('Balance still to collect (₹)'),
            field(oldBalC, '', kb: TextInputType.number),
            label('Note'),
            field(oldNoteC, ''),
            const SizedBox(height: 14),
            btn('Add Old Bill', () {
              if (oldShopId == null) return say('Select a shop');
              final amt = nval(oldAmtC.text);
              if (amt == 0) return say('Enter amount');
              final bal = oldBalC.text.trim().isEmpty ? amt : nval(oldBalC.text);
              sales.add({
                'id': DateTime.now().millisecondsSinceEpoch,
                'shopId': oldShopId,
                'date': oldDateC.text.trim().isEmpty ? todayStr() : oldDateC.text.trim(),
                'total': amt,
                'paid': amt - bal,
                'old': true,
                'note': oldNoteC.text,
                'items': [],
              });
              setState(() {
                oldShopId = null;
                oldSearchC.clear();
                oldAmtC.clear();
                oldBalC.clear();
                oldNoteC.clear();
                oldDateC.text = todayStr();
              });
              save();
            }, dark: true),
          ],
        ]),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF0E5A35), deep2], begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Total to Collect', style: TextStyle(color: Color(0xFFBCDCC4), fontWeight: FontWeight.w700)),
          Text(money(total), style: const TextStyle(color: cream, fontSize: 34, fontWeight: FontWeight.w900)),
        ]),
      ),
      field(creditsSearchC, 'Search credits…', onChanged: (_) => setState(() {})),
      const Padding(
        padding: EdgeInsets.fromLTRB(2, 14, 2, 10),
        child: Text('Creditors', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: ink)),
      ),
      if (cr.isEmpty) const Text('No creditors', style: TextStyle(color: mut)),
      ...cr.map((s) => shopRow(s, fromCredits: true)),
    ]);
  }

  // ---------- Shops ----------
  Widget shopsPage() {
    final list = fzList(shops, shopsSearchC.text, (s) => '${s['name']} ${s['place'] ?? ''}');
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GestureDetector(
          onTap: () => setState(() => addShopOpen = !addShopOpen),
          child: const Text('+ Add Shop', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: ink)),
        ),
        if (addShopOpen) ...[
          label('Shop name'),
          field(sNameC, ''),
          label('Place'),
          field(sPlaceC, ''),
          label('Phone'),
          field(sPhoneC, '', kb: TextInputType.phone),
          const SizedBox(height: 14),
          btn('Add Shop', () {
            final n = sNameC.text.trim();
            if (n.isEmpty) return say('Enter shop name');
            if (shops.any((x) => '${x['name']}'.trim().toLowerCase() == n.toLowerCase())) {
              return say('Already exist');
            }
            final ph = sPhoneC.text.trim();
            shops.add({'id': DateTime.now().millisecondsSinceEpoch, 'name': n, 'place': sPlaceC.text.trim(), 'phone': ph});
            setState(() {
              sNameC.clear();
              sPlaceC.clear();
              sPhoneC.clear();
            });
            save();
            checkNumber(ph);
          }, dark: true),
        ],
      ])),
      field(shopsSearchC, 'Search shop / place', onChanged: (_) => setState(() {})),
      const SizedBox(height: 12),
      ...list.map((s) => shopRow(s)),
    ]);
  }

  Widget shopDetail() {
    final s = shopById(selShop);
    if (s == null) return const SizedBox.shrink();
    final bills = sales.where((x) => '${x['shopId']}' == '${s['id']}').toList().reversed.toList();
    final bal = balance(s['id']);
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ElevatedButton(
            onPressed: () { if (kbFirst()) return; setState(() => selShop = null); },
            style: ElevatedButton.styleFrom(
                backgroundColor: chip,
                foregroundColor: grn,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999))),
            child: const Text('← Back', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text('${s['name']}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: ink))),
          SizedBox(
            width: 90,
            child: ElevatedButton(
              onPressed: () => setState(() {
                editOpen = !editOpen;
                if (editOpen) {
                  eNameC.text = '${s['name']}';
                  ePlaceC.text = '${s['place'] ?? ''}';
                  ePhoneC.text = '${s['phone'] ?? ''}';
                }
              }),
              style: ElevatedButton.styleFrom(
                  backgroundColor: deep,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Edit', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ]),
        Container(
          margin: const EdgeInsets.symmetric(vertical: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: chip, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Balance to collect', style: TextStyle(color: mut)),
            Text(money(bal),
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: bal > 0 ? const Color(0xFFFF6B5E) : bright)),
          ]),
        ),
        if (editOpen) ...[
          label('Shop name'),
          field(eNameC, ''),
          label('Place'),
          field(ePlaceC, ''),
          label('Phone'),
          field(ePhoneC, '', kb: TextInputType.phone),
          const SizedBox(height: 12),
          btn('Save', () {
            final n = eNameC.text.trim();
            if (n.isEmpty) return say('Enter shop name');
            if (shops.any((x) => '${x['id']}' != '${s['id']}' && '${x['name']}'.trim().toLowerCase() == n.toLowerCase())) {
              return say('Already exist');
            }
            s['name'] = n;
            s['place'] = ePlaceC.text.trim();
            s['phone'] = ePhoneC.text.trim();
            setState(() => editOpen = false);
            save();
            checkNumber('${s['phone']}');
          }),
          const SizedBox(height: 10),
          SizedBox(
            width: 150,
            child: ElevatedButton(
              onPressed: () {
                askDel('Delete ${s['name']}?', () async {
                  await snap();
                  db['deletedShops'] = db['deletedShops'] ?? [];
                  (db['deletedShops'] as List).add('${s['name']}'.toLowerCase());
                  db['shops'] = shops.where((x) => '${x['id']}' != '${s['id']}').toList();
                  db['sales'] = sales.where((x) => '${x['shopId']}' != '${s['id']}').toList();
                  db['payments'] = payments.where((x) => '${x['shopId']}' != '${s['id']}').toList();
                  setState(() {
                    selShop = null;
                    editOpen = false;
                  });
                  save();
                  showUndo();
                });
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: redC,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              child: const Text('Delete Shop', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
        if (selFromCredits) ...[
          label('Collect amount (₹)'),
          Row(children: [
            Expanded(child: field(collectC, '', kb: TextInputType.number)),
            const SizedBox(width: 10),
            SizedBox(
              width: 130,
              child: ElevatedButton(
                onPressed: () {
                  final a = nval(collectC.text);
                  if (a > 0) {
                    payments.add({'id': DateTime.now().millisecondsSinceEpoch, 'shopId': s['id'], 'amount': a, 'date': todayStr()});
                    collectC.clear();
                    save();
                    setState(() {});
                  }
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF159A4C),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                child: const Text('Collect', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ),
          ]),
        ],
        const Padding(
          padding: EdgeInsets.fromLTRB(0, 16, 0, 8),
          child: Text('Bills', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: ink)),
        ),
        if (bills.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: chip, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(16)),
            child: const Text('No bills', style: TextStyle(color: mut)),
          ),
        ...bills.map((b) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: chip, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(16)),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${b['date']}${b['old'] == true ? ' · Old bill' : ''}', style: const TextStyle(color: ink)),
                  Text('Balance ${money(nval(b['total']) - nval(b['paid']))}',
                      style: const TextStyle(color: redC, fontSize: 14, fontWeight: FontWeight.w700)),
                ]),
                Text(money(nval(b['total'])), style: const TextStyle(fontWeight: FontWeight.w900, color: ink)),
              ]),
            )),
      ])),
    ]);
  }

  // ---------- Stock ----------
  Widget nameBtn(String name) {
    final sel = purName == name;
    return Expanded(
      child: ElevatedButton(
        onPressed: () => setState(() {
          purName = name;
          final pid = purItemId ?? (products.isNotEmpty ? products[0]['id'] : null);
          final pr = lastPurPrice(name, pid);
          purPriceC.text = pr == 0 ? '' : '${ival(pr)}';
        }),
        style: ElevatedButton.styleFrom(
          backgroundColor: sel ? grn : const Color(0xFF1D2922),
          foregroundColor: sel ? Colors.black : Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        child: tickLabel(name, sel, sel ? Colors.black : Colors.white),
      ),
    );
  }

  void stockStep(dynamic p, int d) {
    splitStock(p);
    final key = purName == 'Rahamath' ? 'stockRahamath' : 'stockBava';
    final before = ival(p[key]);
    p[key] = math.max(0, before + d);
    final delta = ival(p[key]) - before;
    if (delta != 0) {
      for (final x in purchases.reversed) {
        if ('${x['productId']}' == '${p['id']}' && (x['name'] ?? 'Bava') == purName) {
          x['qty'] = math.max(0, ival(x['qty']) + delta);
          break;
        }
      }
    }
    splitStock(p);
    setState(() {});
    syncTimer?.cancel();
    syncTimer = Timer(const Duration(milliseconds: 600), () => save(toast: false));
  }

  Widget stockPage() {
    final purItem = products.where((p) => '${p['id']}' == '${purItemId ?? (products.isNotEmpty ? products[0]['id'] : '')}').toList();
    final purList = fzList(products, purSearchC.text, (p) => '${p['name']}');
    final stockList = fzList(products, stockSearchC.text, (p) => '${p['name']}');
    final purBills = purchases.reversed
        .where((x) => '${x['date'] ?? ''}'.contains(purBillsSearchC.text.trim()))
        .toList();
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GestureDetector(
          onTap: () => setState(() => purOpen = !purOpen),
          child: const Text('+ Purchase Stock', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: ink)),
        ),
        if (purOpen) ...[
          label('Item'),
          field(purSearchC, 'Search item…',
              onTap: () => setState(() {
                    if (purListOpen) {
                      purListOpen = false;
                      purSearchC.clear();
                    } else {
                      purListOpen = true;
                    }
                  }),
              onChanged: (_) => setState(() => purListOpen = true)),
          if (purListOpen)
            Container(
              margin: const EdgeInsets.only(top: 7),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: grn),
              child: Column(
                children: purList
                    .map((p) {
                      final sel = '${purItemId ?? (products.isNotEmpty ? products[0]['id'] : '')}' == '${p['id']}';
                      return ListTile(
                        dense: true,
                        title: Row(children: [
                          Opacity(opacity: sel ? 1 : 0, child: const Text('✓ ', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 17))),
                          Text('${p['name']}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 17)),
                        ]),
                        onTap: () => setState(() {
                          purItemId = p['id'];
                          purSearchC.text = '${p['name']}';
                          purListOpen = false;
                          final pr = lastPurPrice(purName, p['id']);
                          purPriceC.text = pr == 0 ? '' : '${ival(pr)}';
                        }),
                      );
                    })
                    .toList(),
              ),
            ),
          label('Purchase name'),
          Row(children: [nameBtn('Bava'), const SizedBox(width: 10), nameBtn('Rahamath')]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: field(purQtyC, 'Qty', kb: TextInputType.number)),
            const SizedBox(width: 10),
            Expanded(child: field(purPriceC, 'Price/kg ₹', kb: TextInputType.number)),
          ]),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 170,
              child: ElevatedButton(
                onPressed: () {
                  if (purItem.isEmpty) return;
                  final pr = purItem.first;
                  final q = ival(purQtyC.text);
                  final pp = nval(purPriceC.text);
                  if (q <= 0) return say('Qty');
                  splitStock(pr);
                  if (purName == 'Rahamath') {
                    pr['stockRahamath'] = ival(pr['stockRahamath']) + q;
                  } else {
                    pr['stockBava'] = ival(pr['stockBava']) + q;
                  }
                  splitStock(pr);
                  db['purchases'] = db['purchases'] ?? [];
                  purchases.add({
                    'id': DateTime.now().millisecondsSinceEpoch,
                    'productId': pr['id'],
                    'qty': q,
                    'price': pp,
                    'name': purName,
                    'date': todayStr(),
                  });
                  purQtyC.clear();
                  setState(() => purOpen = true); // stays open
                  save();
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF159A4C),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                child: const Text('Save Purchase', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          btn('+ Add New Stock', () => setState(() => newStockOpen = !newStockOpen), dark: true),
          if (newStockOpen) ...[
            label('New stock name'),
            field(newStockC, ''),
            const SizedBox(height: 10),
            btn('Save', () {
              final n = newStockC.text.trim();
              if (n.isEmpty) return say('Name');
              if (products.any((x) => '${x['name']}'.toLowerCase() == n.toLowerCase())) return say('Already exist');
              products.add({'id': DateTime.now().millisecondsSinceEpoch, 'name': n, 'price': 0, 'stock': 0, 'stockBava': 0, 'stockRahamath': 0});
              newStockC.clear();
              setState(() {});
              save();
            }),
          ],
        ],
      ])),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GestureDetector(
          onTap: () => setState(() => purBillsOpen = !purBillsOpen),
          child: const Text('+ Purchase Bills', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: ink)),
        ),
        if (purBillsOpen) ...[
          const SizedBox(height: 10),
          field(purBillsSearchC, 'Search by date', onChanged: (_) => setState(() {})),
          const SizedBox(height: 6),
          if (purBills.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('No purchase bills', style: TextStyle(color: mut))),
          ...purBills.map((x) {
            final pr = products.where((p) => '${p['id']}' == '${x['productId']}').toList();
            return Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: cardC, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(18)),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(pr.isNotEmpty ? '${pr.first['name']}' : 'Item', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ink)),
                  Text('${x['name'] ?? 'Bava'} · ${x['date'] ?? ''}', style: const TextStyle(color: mut)),
                  Text('Qty ${x['qty']} × ${money(nval(x['price']))}/kg', style: const TextStyle(color: mut)),
                ]),
                Text(money(nval(x['qty']) * nval(x['price'])), style: const TextStyle(color: grn, fontSize: 18, fontWeight: FontWeight.w900)),
              ]),
            );
          }),
          const SizedBox(height: 12),
          btn('Delete Bills', () {
            askDel('Delete all purchase bills?', () async {
              await snap();
              db['purchases'] = [];
              setState(() {});
              save();
              showUndo();
            });
          }, color: const Color(0xFF881337)),
        ],
      ])),
      field(stockSearchC, 'Search stock…', onChanged: (_) => setState(() {})),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
        child: Text('$purName Stock', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: ink)),
      ),
      if (stockList.isEmpty) const Text('No stock item found', style: TextStyle(color: mut)),
      ...stockList.map((p) {
        splitStock(p);
        final wst = purName == 'Rahamath' ? ival(p['stockRahamath']) : ival(p['stockBava']);
        final priceC = TextEditingController(text: '${ival(p['price'])}');
        return card(
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink)),
                Text('Price/kg ${money(nval(p['price']))}', style: const TextStyle(color: mut)),
              ]),
              ElevatedButton(
                onPressed: () => askDel('Delete ${p['name']}?', () async {
                  await snap();
                  db['products'] = products.where((x) => '${x['id']}' != '${p['id']}').toList();
                  setState(() {});
                  save();
                  showUndo();
                }),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFC0392B),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                child: const Text('Delete', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              ),
            ]),
            label('Price/kg (₹)'),
            kbWrap(
                'price_${p['id']}',
                Focus(
                  onFocusChange: (has) {
                    if (!has && nval(priceC.text) != nval(p['price'])) {
                      p['price'] = nval(priceC.text);
                      save();
                      setState(() {});
                    }
                  },
                  child: TextField(
              controller: priceC,
              focusNode: kbNode('price_${p['id']}'),
              onTap: () => kbTap('price_${p['id']}'),
              keyboardType: TextInputType.number,
              style: const TextStyle(fontWeight: FontWeight.w600, color: ink),
              decoration: InputDecoration(
                filled: true,
                fillColor: cardC,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: lineC, width: 1.5)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: lineC, width: 1.5)),
              ),
              onSubmitted: (v) {
                p['price'] = nval(v);
                save();
                setState(() {});
              },
                  ),
                )),
            label('Stock'),
            Row(children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => stockStep(p, -1),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: chip, foregroundColor: grn, padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  child: const Text('−', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [grn, deep2]),
                      borderRadius: BorderRadius.circular(14)),
                  child: Text('$wst', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => stockStep(p, 1),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: chip, foregroundColor: grn, padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  child: const Text('+', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                ),
              ),
            ]),
          ]),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        );
      }),
      btn('Reset Stock', () {
        askDel('Reset all stock to 0?', () async {
          await snap();
          for (final p in products) {
            p['stock'] = 0;
            p['stockBava'] = 0;
            p['stockRahamath'] = 0;
          }
          setState(() {});
          save();
          showUndo();
        });
      }, color: const Color(0xFF881337)),
    ]);
  }

  // ---------- Bills ----------
  Future<void> shareBillPdf(dynamic b) async {
    final old = sales
        .where((x) => '${x['shopId']}' == '${b['shopId']}' && '${x['id']}' != '${b['id']}')
        .fold<num>(0, (a, x) => a + nval(x['total']) - nval(x['paid']));
    final shopName = shopById(b['shopId'])?['name'] ?? '';
    final items = (b['items'] as List? ?? []);
    pw.MemoryImage? logo;
    try {
      final bytes = await rootBundle.load('assets/logo-c.png');
      logo = pw.MemoryImage(bytes.buffer.asUint8List());
    } catch (_) {}
    pw.Font? fnt, fntB;
    try {
      fnt = pw.Font.ttf(ByteData.sublistView(base64Decode(rupeeFont)));
      fntB = pw.Font.ttf(ByteData.sublistView(base64Decode(rupeeFontBold)));
    } catch (_) {}
    final doc = pw.Document(theme: (fnt != null && fntB != null) ? pw.ThemeData.withFont(base: fnt, bold: fntB) : null);
    pw.Widget cell(String t, {bool bold = false, bool right = false, bool white = false}) => pw.Padding(
          padding: const pw.EdgeInsets.all(8),
          child: pw.Text(t,
              textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
              style: pw.TextStyle(
                  fontSize: 12,
                  color: white ? pdf.PdfColors.white : null,
                  fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
        );
    final navy = pdf.PdfColor.fromInt(0xFF14285A);
    doc.addPage(pw.Page(
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(children: [
          if (logo != null) pw.Image(logo, width: 56, height: 56),
          pw.SizedBox(width: 12),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('AMC', style: pw.TextStyle(fontSize: 30, fontWeight: pw.FontWeight.bold, color: navy)),
            pw.Text('AYZAK SWEETS', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: navy)),
            pw.Text('Sales Invoice'),
          ]),
        ]),
        pw.SizedBox(height: 18),
        pw.Text('Bill To: $shopName', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.Text('Date: ${b['date']}'),
        pw.SizedBox(height: 14),
        pw.Table(
          border: pw.TableBorder.all(),
          columnWidths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(1), 2: pw.FlexColumnWidth(1.4), 3: pw.FlexColumnWidth(1.4)},
          children: [
            pw.TableRow(
                decoration: pw.BoxDecoration(color: navy),
                children: [
                  cell('Item', bold: true, white: true),
                  cell('Qty', bold: true, right: true, white: true),
                  cell('Rate', bold: true, right: true, white: true),
                  cell('Amount', bold: true, right: true, white: true)
                ]),
            ...items.map((i) => pw.TableRow(children: [
                  cell('${i['name']}'),
                  cell('${i['qty']}', right: true),
                  cell(money(nval(i['price'])), right: true),
                  cell(money(nval(i['qty']) * nval(i['price'])), right: true),
                ])),
            pw.TableRow(children: [cell('Old Balance'), cell(''), cell(''), cell(money(old), right: true)]),
            pw.TableRow(children: [
              cell(''),
              cell(''),
              cell('Total', bold: true, right: true),
              cell(money(nval(b['total']) + old), bold: true, right: true)
            ]),
            pw.TableRow(children: [
              cell(''),
              cell(''),
              cell('Paid', right: true),
              cell(money(nval(b['paid'])), right: true)
            ]),
            pw.TableRow(decoration: pw.BoxDecoration(color: navy), children: [
              cell(''),
              cell(''),
              cell('Balance', bold: true, right: true, white: true),
              cell(money(nval(b['total']) + old - nval(b['paid'])), bold: true, right: true, white: true),
            ]),
          ],
        ),
      ]),
    ));
    final bytes = await doc.save();
    await Printing.sharePdf(bytes: bytes, filename: 'AMC-Bill.pdf');
  }

  void billView(dynamic b) {
    final old = sales
        .where((x) => '${x['shopId']}' == '${b['shopId']}' && '${x['id']}' != '${b['id']}')
        .fold<num>(0, (a, x) => a + nval(x['total']) - nval(x['paid']));
    final items = (b['items'] as List? ?? []);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: deep,
            foregroundColor: Colors.white,
            title: const Text('Bill'),
            actions: [
              TextButton.icon(
                onPressed: () => shareBillPdf(b),
                icon: const Icon(Icons.picture_as_pdf, color: Colors.white),
                label: const Text('PDF Share', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          body: ListView(padding: const EdgeInsets.all(20), children: [
            Row(children: [
              Image.asset('assets/logo-c.png', width: 56, height: 56),
              const SizedBox(width: 12),
              const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('AMC', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF14285A))),
                Text('AYZAK SWEETS', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF14285A))),
                Text('Sales Invoice'),
              ]),
            ]),
            const SizedBox(height: 18),
            Text('Bill To: ${shopById(b['shopId'])?['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
            Text('Date: ${b['date']}'),
            const SizedBox(height: 14),
            Table(
              border: TableBorder.all(),
              columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1.4), 3: FlexColumnWidth(1.4)},
              children: [
                const TableRow(
                  decoration: BoxDecoration(color: Color(0xFF14285A)),
                  children: [
                    Padding(padding: EdgeInsets.all(10), child: Text('Item', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                    Padding(padding: EdgeInsets.all(10), child: Text('Qty', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                    Padding(padding: EdgeInsets.all(10), child: Text('Rate', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                    Padding(padding: EdgeInsets.all(10), child: Text('Amount', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                  ],
                ),
                ...items.map((i) => TableRow(children: [
                      Padding(padding: const EdgeInsets.all(10), child: Text('${i['name']}')),
                      Padding(padding: const EdgeInsets.all(10), child: Text('${i['qty']}', textAlign: TextAlign.right)),
                      Padding(padding: const EdgeInsets.all(10), child: Text(money(nval(i['price'])), textAlign: TextAlign.right)),
                      Padding(padding: const EdgeInsets.all(10), child: Text(money(nval(i['qty']) * nval(i['price'])), textAlign: TextAlign.right)),
                    ])),
                TableRow(children: [
                  const Padding(padding: EdgeInsets.all(10), child: Text('Old Balance')),
                  const SizedBox.shrink(),
                  const SizedBox.shrink(),
                  Padding(padding: const EdgeInsets.all(10), child: Text(money(old), textAlign: TextAlign.right)),
                ]),
                TableRow(children: [
                  const SizedBox.shrink(),
                  const SizedBox.shrink(),
                  const Padding(padding: EdgeInsets.all(10), child: Text('Total', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800))),
                  Padding(padding: const EdgeInsets.all(10), child: Text(money(nval(b['total']) + old), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800))),
                ]),
                TableRow(children: [
                  const SizedBox.shrink(),
                  const SizedBox.shrink(),
                  const Padding(padding: EdgeInsets.all(10), child: Text('Paid', textAlign: TextAlign.right)),
                  Padding(padding: const EdgeInsets.all(10), child: Text(money(nval(b['paid'])), textAlign: TextAlign.right)),
                ]),
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFF14285A)),
                  children: [
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const Padding(padding: EdgeInsets.all(10), child: Text('Balance', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                    Padding(padding: const EdgeInsets.all(10), child: Text(money(nval(b['total']) + old - nval(b['paid'])), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                  ],
                ),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  void billOpts(dynamic b) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: grn,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Bill', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
        content: Row(children: [
          Expanded(
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                billView(b);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
              child: const Text('Share', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                askDel('Delete bill?', () async {
                  await snap();
                  db['sales'] = sales.where((x) => '${x['id']}' != '${b['id']}').toList();
                  setState(() {});
                  save();
                  showUndo();
                });
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
              child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close', style: TextStyle(color: Colors.white))),
        ],
      ),
    );
  }

  Widget billsPage() {
    final list = fzList(sales.reversed.toList(), billsSearchC.text,
        (b) => '${shopById(b['shopId'])?['name'] ?? 'Cash'} ${b['date'] ?? ''}');
    return ListView(padding: const EdgeInsets.fromLTRB(10, 10, 10, 24), children: [
      field(billsSearchC, 'Search by shop name', onChanged: (_) => setState(() {})),
      const SizedBox(height: 12),
      if (list.isEmpty) const Text('No bills', style: TextStyle(color: mut)),
      ...list.map((b) {
        final bal = nval(b['total']) - nval(b['paid']);
        final name = b['shopId'] != null
            ? '${shopById(b['shopId'])?['name'] ?? 'Shop'}'
            : (b['payMethod'] == 'Cash sale' ? 'Cash' : '${b['payMethod'] ?? 'Cash'}');
        return GestureDetector(
          onTap: () => billOpts(b),
          child: Container(
            margin: const EdgeInsets.only(bottom: 11),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(color: cardC, border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ink)),
                Text('${b['date']}${b['old'] == true ? ' · Old bill' : ''}', style: const TextStyle(color: mut)),
                Text('Paid ${money(nval(b['paid']))}', style: const TextStyle(color: mut)),
                Text('Balance ${money(bal)}', style: const TextStyle(color: redC, fontWeight: FontWeight.w700)),
              ]),
              Text(money(nval(b['total'])), style: const TextStyle(color: grn, fontSize: 18, fontWeight: FontWeight.w900)),
            ]),
          ),
        );
      }),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Backup', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: ink)),
        const SizedBox(height: 8),
        Text('Google sync: klbrothings@gmail.com\nLast sync: ${fmtTs(db['lastSync'])}', style: const TextStyle(color: mut)),
        const SizedBox(height: 6),
        Text('Last backup: ${fmtTs(db['lastBackup'])}', style: const TextStyle(color: mut)),
        const SizedBox(height: 14),
        btn('Export backup', () async {
          db['lastBackup'] = DateTime.now().millisecondsSinceEpoch;
          save(toast: false);
          setState(() {});
          final dir = await getTemporaryDirectory();
          final f = File('${dir.path}/amc-backup.json');
          await f.writeAsString(jsonEncode(db));
          await Share.shareXFiles([XFile(f.path)], text: 'AMC backup');
        }, dark: true),
        const SizedBox(height: 12),
        label('Import backup'),
        btn('Choose backup file', () async {
          final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json'], withData: true);
          final bytes = res?.files.single.bytes;
          if (bytes == null) return;
          try {
            final parsed = jsonDecode(utf8.decode(bytes));
            if (parsed is Map<String, dynamic> && parsed['products'] != null) {
              setState(() {
                db = parsed;
                seed();
              });
              save();
            } else {
              say('Wrong file');
            }
          } catch (_) {
            say('Wrong file');
          }
        }, dark: true),
      ])),
      btn('Reset App', () {
        askDel('Reset App? All data will be deleted — shops, bills, stock, credits.', () async {
          await snap();
          setState(() {
            db = defaultDb();
            seed();
            selShop = null;
            billing = false;
          });
          save();
          showUndo();
        }, yes: 'Reset');
      }, color: const Color(0xFF881337)),
    ]);
  }

  // ---------- shell ----------
  @override
  Widget build(BuildContext context) {
    const pageNames = ['Home', 'Credits', 'Shops', 'Truck Stock', 'Bills'];
    final title = selShop != null
        ? '${shopById(selShop)?['name'] ?? 'Shop'}'
        : (billing ? 'New Bill' : pageNames[page]);
    Widget body;
    if (!loaded) {
      body = const Center(child: CircularProgressIndicator(color: grn));
    } else if (selShop != null) {
      body = shopDetail();
    } else if (billing) {
      body = billingPage();
    } else {
      body = [homePage(), creditsPage(), shopsPage(), stockPage(), billsPage()][page];
    }
    final kbOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    return PopScope(
      canPop: !kbOpen && selShop == null && curKey() == 'home',
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        backPage();
      },
      child: Scaffold(
      body: Stack(children: [
        Column(children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 18, 20, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFF0E5A35), deep, deep2], begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 50, child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Image.asset('assets/logo-c.png', width: 50, height: 52),
                const SizedBox(height: 8),
                Visibility(
                  visible: selShop == null && curKey() != 'home',
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: IconButton(
                    onPressed: backPage,
                    icon: const Icon(Icons.chevron_left, color: cream, size: 24),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withOpacity(0.13),
                      side: BorderSide(color: Colors.white.withOpacity(0.28), width: 1.5),
                      fixedSize: const Size(42, 42),
                      minimumSize: const Size(42, 42),
                      maximumSize: const Size(42, 42),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      alignment: Alignment.center,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ])),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('AMC', style: TextStyle(color: cream, fontSize: 36, fontWeight: FontWeight.w900, height: 1)),
                  const Text('Ayzak Sweets', style: TextStyle(color: cream, fontSize: 19, fontWeight: FontWeight.w800)),
                  Text(title, style: const TextStyle(color: Color(0xFFCFE6D4), fontSize: 17, fontWeight: FontWeight.w600)),
                  const Text('v1.3', style: TextStyle(color: Color(0xFFA9CBB2), fontSize: 13, fontWeight: FontWeight.w700)),
                ]),
              ),
              SizedBox(
                width: 148,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.13),
                      border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.5),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const Icon(Icons.account_balance_wallet_outlined, color: cream, size: 20),
                      const SizedBox(width: 7),
                      Text(money(mixedProfit()), style: const TextStyle(color: cream, fontWeight: FontWeight.w700, fontSize: 14.5)),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.13),
                          border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.5),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(fmtDate(), textAlign: TextAlign.center, style: const TextStyle(color: cream, fontWeight: FontWeight.w700, fontSize: 14.5)),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: () async {
                        await pullSync();
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.refresh, color: cream, size: 20),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white.withOpacity(0.13),
                        side: BorderSide(color: Colors.white.withOpacity(0.28), width: 1.5),
                        fixedSize: const Size(42, 42),
                        minimumSize: const Size(42, 42),
                        maximumSize: const Size(42, 42),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
          Expanded(child: body),
        ]),
        if (pinMode.isNotEmpty) pinOverlay(),
        if (toastText != null)
          Center(
            child: Container(
              width: 150,
              height: 150,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: toastRed
                      ? const [Color(0xFFE11D48), Color(0xFF881337)]
                      : const [Color(0xFF25B863), Color(0xFF0B4A2C)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 24, offset: Offset(0, 10))],
              ),
              child: Text(toastText!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, height: 1.5)),
            ),
          ),
      ]),
      bottomNavigationBar: Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 10),
        decoration: BoxDecoration(
          color: cardC,
          border: Border.all(color: lineC, width: 1.5),
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: NavigationBar(
          height: 64,
          backgroundColor: Colors.transparent,
          elevation: 0,
          indicatorColor: grn,
          selectedIndex: billing ? 0 : page,
          onDestinationSelected: (i) =>
              goKey(const ['home', 'credits', 'shops', 'stock', 'bills'][i]),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: Colors.white), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.credit_card_outlined), selectedIcon: Icon(Icons.credit_card, color: Colors.white), label: 'Credits'),
            NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront, color: Colors.white), label: 'Shops'),
            NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2, color: Colors.white), label: 'Stock'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long, color: Colors.white), label: 'Bills'),
          ],
        ),
      ),
      ),
    );
  }
}
