import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/* ---------- colours ---------- */
const ink = Color(0xFF3A0F34);
const gold = Color(0xFFEAAA00);
const ice = Color(0xFFDDE3E8);
const surf = Color(0xFFF6F8FA);
const surf2 = Color(0xFFEAEEF2);
const lineC = Color(0xFFC2CBD3);
const muted = Color(0xFF6B5668);
const plum = Color(0xFF7A3B72);
const goldDeep = Color(0xFF8A6200);
const redC = Color(0xFFB3261E);

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
int openSheets = 0;

/* ---------- helpers ---------- */
double nn(dynamic v) => (v as num).toDouble();
double r2(num n) => (n * 100).round() / 100;
String uid() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    Random().nextInt(9999).toRadixString(36);

String grp(String s) {
  if (s.length <= 3) return s;
  final last = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  rest = rest.replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+$)'), (m) => '${m[1]},');
  return '$rest,$last';
}

String money(num n) {
  final v = r2(n);
  final neg = v < 0;
  final a = v.abs();
  final ip = a.floor();
  final fp = ((a - ip) * 100).round();
  var s = grp(ip.toString());
  if (fp > 0 && fp < 100) {
    var f = fp.toString().padLeft(2, '0');
    if (f.endsWith('0')) f = f.substring(0, 1);
    s += '.$f';
  }
  return '${neg ? '-' : ''}₹$s';
}

String num3(double q) {
  if (q == q.roundToDouble()) return q.toInt().toString();
  return double.parse(q.toStringAsFixed(3)).toString();
}

String qtyLabel(double q, String unit) {
  if (unit == 'pc') return '${num3(q)} pc';
  return q < 1 ? '${(q * 1000).round()} g' : '${num3(q)} kg';
}

double? parseNum(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

String fmtDate(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${d.day.toString().padLeft(2, '0')} ${m[d.month - 1]} ${d.year}, '
      '${h.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'pm' : 'am'}';
}

bool validUpi(String v) =>
    RegExp(r'^[A-Za-z0-9._\-]{2,}@[A-Za-z][A-Za-z0-9.\-]{1,}$').hasMatch(v);

/* ---------- data store ---------- */
Map<String, dynamic> seed() {
  final loose = <List<dynamic>>[
    ['Arhar Daal', 160, 'kg'],
    ['Moong daal', 118, 'kg'],
    ['Sugar (chini)', 45, 'kg'],
    ['Basmati rice', 110, 'kg'],
    ['Brown egg', 8, 'pc'],
    ['Coconut', 35, 'pc'],
    ['Egg', 7, 'pc'],
    ['Ilaichi', 2400, 'kg'],
  ]
      .map<Map<String, dynamic>>((a) => {
            'id': uid(),
            'name': a[0],
            'price': (a[1] as num).toDouble(),
            'unit': a[2],
          })
      .toList();
  final products = <Map<String, dynamic>>[
    {'code': '8901000000011', 'name': 'Sample soap', 'price': 30.0},
    {'code': '8901000000028', 'name': 'Sample biscuit', 'price': 10.0},
  ];
  return {
    'shop': {'name': 'My Store', 'upi': '', 'payee': ''},
    'products': products,
    'loose': loose,
    'bill': <Map<String, dynamic>>[
      {'id': uid(), 'kind': 'code', 'ref': '8901000000028', 'name': 'Sample biscuit', 'qty': 1.0, 'unit': 'pc', 'rate': 10.0, 'amount': 10.0},
      {'id': uid(), 'kind': 'loose', 'ref': loose[1]['id'], 'name': 'Moong daal', 'qty': 1.2, 'unit': 'kg', 'rate': 118.0, 'amount': 141.6},
    ],
    'discount': 0.0,
    'sales': <Map<String, dynamic>>[],
    'ledger': <Map<String, dynamic>>[],
    'demoBill': true,
    'demoItems': true,
    'dayStart': 0,
  };
}

class Store extends ChangeNotifier {
  static const key = 'store-billing-flutter-v1';
  Map<String, dynamic> d = seed();
  SharedPreferences? prefs;

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    final r = prefs!.getString(key);
    if (r != null) {
      try {
        final o = jsonDecode(r);
        if (o is Map<String, dynamic> && o['products'] is List) d = o;
      } catch (_) {}
    }
    fix();
  }

  void fix() {
    d['shop'] ??= {'name': 'My Store', 'upi': '', 'payee': ''};
    final s = d['shop'] as Map<String, dynamic>;
    s['name'] ??= 'My Store';
    s['upi'] ??= '';
    s['payee'] ??= '';
    d['products'] ??= <Map<String, dynamic>>[];
    d['loose'] ??= <Map<String, dynamic>>[];
    d['bill'] ??= <Map<String, dynamic>>[];
    d['sales'] ??= <Map<String, dynamic>>[];
    d['ledger'] ??= <Map<String, dynamic>>[];
    d['discount'] ??= 0.0;
    d['dayStart'] ??= 0;
  }

  void save() {
    try {
      prefs?.setString(key, jsonEncode(d));
    } catch (_) {}
    notifyListeners();
  }

  Map<String, dynamic> get shop => d['shop'] as Map<String, dynamic>;
  String get shopName => shop['name'] as String;
  String get upi => shop['upi'] as String;
  String get payee => shop['payee'] as String;
  List<Map<String, dynamic>> get products => (d['products'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get loose => (d['loose'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get bill => (d['bill'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get sales => (d['sales'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get ledger => (d['ledger'] as List).cast<Map<String, dynamic>>();
  double get discount => nn(d['discount']);
  bool get demoBill => d['demoBill'] == true;
  bool get demoItems => d['demoItems'] == true;

  double get sum => r2(bill.fold<double>(0, (a, l) => a + nn(l['amount'])));
  double get finalAmt => max(0, r2(sum - discount));

  bool hasProduct(String code) => products.any((p) => p['code'] == code);

  bool counts(int ts) {
    final t = DateTime.fromMillisecondsSinceEpoch(ts);
    final n = DateTime.now();
    final same = t.year == n.year && t.month == n.month && t.day == n.day;
    return same && ts >= ((d['dayStart'] ?? 0) as int);
  }

  Map<String, dynamic>? addCode(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return null;
    final i = products.indexWhere((p) => p['code'] == code);
    if (i < 0) return null;
    final p = products[i];
    final ex = bill.where((l) => l['kind'] == 'code' && l['ref'] == code).toList();
    if (ex.isNotEmpty) {
      final l = ex.first;
      l['qty'] = nn(l['qty']) + 1;
      l['amount'] = r2(nn(l['qty']) * nn(l['rate']));
    } else {
      bill.add({
        'id': uid(), 'kind': 'code', 'ref': code, 'name': p['name'],
        'qty': 1.0, 'unit': 'pc', 'rate': nn(p['price']), 'amount': nn(p['price']),
      });
    }
    save();
    return p;
  }

  void clearBill() {
    d['bill'] = <Map<String, dynamic>>[];
    d['discount'] = 0.0;
    d['demoBill'] = false;
    save();
  }

  Map<String, dynamic> finalizeSale(String mode, String customer) {
    final sale = <String, dynamic>{
      'id': uid(),
      'ts': DateTime.now().millisecondsSinceEpoch,
      'items': bill
          .map((l) => {'name': l['name'], 'qty': nn(l['qty']), 'unit': l['unit'], 'rate': nn(l['rate']), 'amount': nn(l['amount'])})
          .toList(),
      'total': sum,
      'final': finalAmt,
      'mode': mode,
      'customer': customer,
    };
    sales.insert(0, sale);
    if (sales.length > 600) sales.removeRange(600, sales.length);
    if (mode == 'udhaar') {
      ledger.add({'id': uid(), 'ts': sale['ts'], 'name': customer, 'amt': sale['final'], 'note': 'Bill'});
    }
    d['bill'] = <Map<String, dynamic>>[];
    d['discount'] = 0.0;
    d['demoBill'] = false;
    save();
    return sale;
  }

  List<MapEntry<String, double>> balances() {
    final m = <String, double>{};
    for (final e in ledger) {
      final n = e['name'] as String;
      m[n] = r2((m[n] ?? 0) + nn(e['amt']));
    }
    final l = m.entries.where((e) => e.value > 0).toList();
    l.sort((a, b) => b.value.compareTo(a.value));
    return l;
  }
}

final Store store = Store();

/* ---------- toast / sheets ---------- */
void toast(String m, {bool warn = false}) {
  final o = navKey.currentState?.overlay;
  if (o == null) return;
  late OverlayEntry e;
  e = OverlayEntry(
    builder: (_) => Positioned(
      bottom: 110,
      left: 20,
      right: 20,
      child: IgnorePointer(
        child: Center(
          child: Material(
            color: warn ? redC : ink,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(m, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
          ),
        ),
      ),
    ),
  );
  o.insert(e);
  Future.delayed(const Duration(milliseconds: 2400), () {
    if (e.mounted) e.remove();
  });
}

void closeAll() => navKey.currentState?.popUntil((r) => r.isFirst);

Future<T?> sheet<T>(String title, Widget Function(BuildContext) body) {
  openSheets++;
  return showModalBottomSheet<T>(
    context: navKey.currentContext!,
    isScrollControlled: true,
    backgroundColor: surf,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (c) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.92),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 8, 0),
              child: Row(children: [
                Expanded(child: Text(title, style: ts(22, w: FontWeight.w700))),
                IconButton(onPressed: () => Navigator.of(c).pop(), icon: const Icon(Icons.close, color: ink)),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 20),
                child: body(c),
              ),
            ),
          ],
        ),
      ),
    ),
  ).whenComplete(() => openSheets--);
}

/* ---------- small widgets ---------- */
TextStyle ts(double s, {FontWeight w = FontWeight.w400, Color c = ink}) =>
    TextStyle(fontSize: s, fontWeight: w, color: c);

Widget gap([double h = 12]) => SizedBox(height: h);

Widget btn(String t, VoidCallback? f, {Color bg = gold, Color fg = ink, Color? border, double size = 18}) {
  return SizedBox(
    width: double.infinity,
    child: TextButton(
      onPressed: f,
      style: TextButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: border != null ? BorderSide(color: border, width: 1.5) : BorderSide.none,
        ),
      ),
      child: Text(t, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: size)),
    ),
  );
}

Widget btnOutline(String t, VoidCallback? f, {Color color = ink}) =>
    btn(t, f, bg: Colors.transparent, fg: color, border: color, size: 16);

Widget field(String label, TextEditingController c,
    {TextInputType? kt, String? hint, bool big = false, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmit, bool autofocus = false, int lines = 1, bool enabled = true}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: ts(13, c: muted)),
      const SizedBox(height: 6),
      TextField(
        controller: c,
        keyboardType: kt,
        autofocus: autofocus,
        enabled: enabled,
        maxLines: lines,
        onChanged: onChanged,
        onSubmitted: onSubmit,
        textAlign: big ? TextAlign.center : TextAlign.start,
        style: TextStyle(fontSize: big ? 32 : 17, fontWeight: big ? FontWeight.w700 : FontWeight.w400, color: ink),
        decoration: InputDecoration(
          hintText: hint,
          filled: true,
          fillColor: Colors.white,
          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: big ? 10 : 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: lineC, width: 1.5)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: ink, width: 1.5)),
          disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: lineC, width: 1.5)),
        ),
      ),
    ],
  );
}

Widget h3(String t) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.only(left: 8),
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: gold, width: 4))),
        child: Text(t, style: ts(17, w: FontWeight.w700)),
      ),
    );

Widget hint(String t, {TextAlign a = TextAlign.start}) => Text(t, textAlign: a, style: ts(13, c: muted));

Widget emptyBox(String title, String msg) => Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 18),
      decoration: BoxDecoration(border: Border.all(color: lineC, width: 1.5), borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        Text(title, style: ts(20, w: FontWeight.w700)),
        if (msg.isNotEmpty) ...[const SizedBox(height: 4), Text(msg, textAlign: TextAlign.center, style: ts(14, c: muted))],
      ]),
    );

Widget listBox(List<Widget> rows) {
  final kids = <Widget>[];
  for (var i = 0; i < rows.length; i++) {
    if (i > 0) kids.add(const Divider(height: 1, color: lineC));
    kids.add(rows[i]);
  }
  return Container(
    decoration: BoxDecoration(color: surf, border: Border.all(color: lineC), borderRadius: BorderRadius.circular(16)),
    clipBehavior: Clip.antiAlias,
    child: Column(children: kids),
  );
}

Widget listRow({required Widget left, required Widget right, VoidCallback? onTap}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(children: [Expanded(child: left), const SizedBox(width: 12), right]),
      ),
    );

Widget leftCol(String title, String? sub) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: ts(16, w: FontWeight.w600)),
        if (sub != null) Text(sub, style: ts(12, c: muted)),
      ],
    );

Widget rightCol(String top, String? sub, {Color c = ink}) => Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(top, style: ts(17, w: FontWeight.w700, c: c)),
        if (sub != null) Text(sub, style: ts(12, c: muted)),
      ],
    );

Widget sq(IconData i, VoidCallback f, {Color bg = surf2, Color fg = ink, double size = 32}) => SizedBox(
      width: size,
      height: size,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(borderRadius: BorderRadius.circular(9), onTap: f, child: Icon(i, size: 16, color: fg)),
      ),
    );

Widget chip(String t, VoidCallback f) => ActionChip(
      label: Text(t, style: ts(14)),
      onPressed: f,
      backgroundColor: surf,
      side: const BorderSide(color: lineC, width: 1.5),
      shape: const StadiumBorder(),
    );

Widget seg(List<List<String>> opts, String sel, ValueChanged<String> f, {Color active = ink, Color activeFg = Colors.white}) {
  return Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: surf, border: Border.all(color: lineC), borderRadius: BorderRadius.circular(14)),
    child: Row(
      children: opts.map((o) {
        final on = o[0] == sel;
        return Expanded(
          child: GestureDetector(
            onTap: () => f(o[0]),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(color: on ? active : Colors.transparent, borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: Text(o[1], style: ts(15, w: FontWeight.w600, c: on ? activeFg : muted)),
            ),
          ),
        );
      }).toList(),
    ),
  );
}

class ArmBtn extends StatefulWidget {
  final String label;
  final VoidCallback onGo;
  const ArmBtn(this.label, this.onGo, {super.key});
  @override
  State<ArmBtn> createState() => _ArmBtnState();
}

class _ArmBtnState extends State<ArmBtn> {
  bool armed = false;
  Timer? t;
  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return btnOutline(armed ? 'Sure? Tap again to delete' : widget.label, () {
      if (!armed) {
        setState(() => armed = true);
        t = Timer(const Duration(milliseconds: 3500), () {
          if (mounted) setState(() => armed = false);
        });
      } else {
        widget.onGo();
      }
    }, color: redC);
  }
}

/* ---------- app ---------- */
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.init();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      title: 'Store Billing',
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: ice,
        colorScheme: ColorScheme.fromSeed(seedColor: ink, primary: ink, secondary: gold),
      ),
      home: const Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (c, _) {
        final today = store.sales.where((s) => store.counts(s['ts'] as int)).fold<double>(0, (a, s) => a + nn(s['final']));
        final pages = <Widget>[const BillTab(), const ItemsTab(), const LedgerTab(), const SettingsTab()];
        return Scaffold(
          body: SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Store Billing', style: ts(12, c: muted)),
                      Text(store.shopName, maxLines: 2, overflow: TextOverflow.ellipsis, style: ts(24, w: FontWeight.w700)),
                    ]),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(12)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text("Today's sales", style: ts(11, c: ice)),
                      Text(money(today), style: ts(20, w: FontWeight.w700, c: gold)),
                    ]),
                  ),
                ]),
              ),
              Expanded(child: pages[tab]),
            ]),
          ),
          bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: double.infinity,
              color: surf,
              padding: const EdgeInsets.only(top: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('Built by ', style: ts(11, c: muted)),
                Text('Er_Asad Aqbal', style: ts(11, w: FontWeight.w600)),
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(99)),
                  child: Text('ERAQ', style: ts(10, w: FontWeight.w700, c: gold)),
                ),
              ]),
            ),
            NavigationBar(
              backgroundColor: surf,
              indicatorColor: gold,
              selectedIndex: tab,
              onDestinationSelected: (i) => setState(() => tab = i),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Bill'),
                NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Items'),
                NavigationDestination(icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart), label: 'Hisaab'),
                NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
              ],
            ),
          ]),
        );
      },
    );
  }
}

/* ---------- BILL TAB ---------- */
class BillTab extends StatefulWidget {
  const BillTab({super.key});
  @override
  State<BillTab> createState() => _BillTabState();
}

class _BillTabState extends State<BillTab> {
  MobileScannerController? mc;
  String last = '';
  int lastT = 0;

  bool get camOn => mc != null;

  void openCam() {
    setState(() => mc = MobileScannerController(facing: CameraFacing.back));
  }

  void closeCam() {
    final m = mc;
    setState(() => mc = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => m?.dispose());
  }

  @override
  void dispose() {
    mc?.dispose();
    super.dispose();
  }

  void onDetect(BarcodeCapture cap) {
    if (openSheets > 0) return;
    for (final b in cap.barcodes) {
      final code = b.rawValue?.trim();
      if (code == null || code.isEmpty) continue;
      if (!store.hasProduct(code)) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (code == last && now - lastT < 2500) {
        lastT = now;
        return;
      }
      last = code;
      lastT = now;
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.click);
      final p = store.addCode(code);
      if (p != null) toast('${p['name']}  ${money(nn(p['price']))}');
      return;
    }
  }

  Widget camPanel() {
    return Container(
      height: 280,
      margin: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(fit: StackFit.expand, children: [
          MobileScanner(controller: mc!, onDetect: onDetect),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 60),
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.white70, width: 2.5), borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: ink.withOpacity(.65), borderRadius: BorderRadius.circular(99)),
                child: Text('Point at the barcode', style: ts(13, c: Colors.white)),
              ),
              const Spacer(),
              _camBtn(Icons.flashlight_on, () => mc?.toggleTorch()),
              const SizedBox(width: 8),
              _camBtn(Icons.close, closeCam),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _camBtn(IconData i, VoidCallback f) => Material(
        color: Colors.white.withOpacity(.9),
        shape: const CircleBorder(),
        child: InkWell(customBorder: const CircleBorder(), onTap: f, child: SizedBox(width: 38, height: 38, child: Icon(i, color: ink, size: 20))),
      );

  Widget lineRow(Map<String, dynamic> l) {
    final kg = l['kind'] == 'loose' && l['unit'] == 'kg';
    final rate = kg ? '${money(nn(l['rate']))}/kg' : money(nn(l['rate']));
    Widget sub;
    if (l['kind'] == 'code') {
      sub = Row(children: [
        sq(Icons.remove, () {
          l['qty'] = nn(l['qty']) - 1;
          if (nn(l['qty']) <= 0) {
            store.bill.remove(l);
            if (store.bill.isEmpty) store.d['discount'] = 0.0;
          } else {
            l['amount'] = r2(nn(l['qty']) * nn(l['rate']));
          }
          store.save();
        }),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(num3(nn(l['qty'])), style: ts(16, w: FontWeight.w700))),
        sq(Icons.add, () {
          l['qty'] = nn(l['qty']) + 1;
          l['amount'] = r2(nn(l['qty']) * nn(l['rate']));
          store.save();
        }),
        const SizedBox(width: 8),
        Text('× $rate', style: ts(13, c: muted)),
      ]);
    } else {
      sub = Row(children: [
        Text('${qtyLabel(nn(l['qty']), l['unit'] as String)}  ·  $rate', style: ts(13, c: muted)),
        const SizedBox(width: 8),
        sq(Icons.edit, () {
          final it = store.loose.firstWhere((i) => i['id'] == l['ref'],
              orElse: () => {'id': l['ref'], 'name': l['name'], 'price': nn(l['rate']), 'unit': l['unit']});
          looseSheet(it, editLine: l);
        }, bg: gold),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l['name'] as String, style: ts(16, w: FontWeight.w600)),
            const SizedBox(height: 4),
            sub,
          ]),
        ),
        Text(money(nn(l['amount'])), style: ts(19, w: FontWeight.w700)),
        const SizedBox(width: 8),
        sq(Icons.delete_outline, () {
          store.bill.remove(l);
          if (store.bill.isEmpty) store.d['discount'] = 0.0;
          store.save();
        }, fg: redC),
      ]),
    );
  }

  Widget foot() {
    final s = store.sum, f = store.finalAmt, dd = r2(s - f);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: surf, border: Border.all(color: lineC), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('${store.bill.length} items', style: ts(14, c: muted)),
          if (dd != 0) Text(money(s), style: const TextStyle(fontSize: 14, color: muted, decoration: TextDecoration.lineThrough)),
        ]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: gold, width: 6))),
            child: Text(money(f), style: ts(44, w: FontWeight.w700)),
          ),
          SizedBox(width: 44, height: 44, child: Material(color: gold, borderRadius: BorderRadius.circular(12), child: InkWell(borderRadius: BorderRadius.circular(12), onTap: finalSheet, child: const Icon(Icons.edit, color: ink)))),
        ]),
        if (dd > 0) Text('Discount ${money(dd)}', style: ts(14, c: plum)),
        if (dd < 0) Text('Extra ${money(-dd)}', style: ts(14, c: plum)),
        gap(10),
        Row(children: [
          Expanded(flex: 14, child: btn('Online QR', onlineSheet, bg: ink, fg: Colors.white, size: 17)),
          const SizedBox(width: 8),
          Expanded(
            flex: 10,
            child: btn('Cash', () {
              if (store.bill.isNotEmpty) showReceipt(store.finalizeSale('cash', ''), true);
            }, size: 17),
          ),
          const SizedBox(width: 8),
          Expanded(flex: 10, child: btn('Udhaar', udhaarSheet, bg: Colors.transparent, fg: ink, border: ink, size: 17)),
        ]),
        Center(child: TextButton(onPressed: store.clearBill, child: Text('Clear whole bill', style: ts(14, c: muted)))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (c, _) {
        return Stack(children: [
          ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 110), children: [
            Row(children: [
              Expanded(child: Text('Tap the round button below to scan', style: ts(14, c: muted))),
              TextButton(onPressed: typeSheet, child: Text('Type barcode number', style: ts(14, w: FontWeight.w600))),
            ]),
            btn('Loose items', loosePicker),
            gap(12),
            if (camOn) camPanel(),
            if (store.demoBill && store.bill.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                decoration: BoxDecoration(color: const Color(0xFFFBEBB8), border: Border.all(color: gold, width: 1.5), borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Expanded(child: Text('This is a sample bill. Clear it before real billing.', style: ts(14))),
                  TextButton(onPressed: store.clearBill, child: Text('Clear', style: ts(13, w: FontWeight.w600))),
                ]),
              ),
            if (store.bill.isEmpty)
              emptyBox('Bill is empty', 'Scan a barcode above or pick a loose item.')
            else
              listBox(store.bill.map(lineRow).toList()),
            if (store.bill.isNotEmpty) ...[gap(12), foot()],
          ]),
          if (!camOn)
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(
                child: Material(
                  color: gold,
                  elevation: 6,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: openCam,
                    child: const SizedBox(width: 72, height: 72, child: Icon(Icons.qr_code_scanner, size: 34, color: ink)),
                  ),
                ),
              ),
            ),
        ]);
      },
    );
  }
}

/* ---------- SHEETS ---------- */
void typeSheet() {
  final t = TextEditingController();
  sheet('Type barcode number', (c) {
    void go() {
      final v = t.text.trim();
      if (v.isEmpty) {
        toast('Enter barcode', warn: true);
        return;
      }
      Navigator.of(c).pop();
      final p = store.addCode(v);
      if (p == null) {
        toast('This barcode is not added yet. Add it from Items.', warn: true);
      } else {
        toast('${p['name']}  ${money(nn(p['price']))}');
      }
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      field('Barcode number', t, kt: TextInputType.number, autofocus: true, onSubmit: (_) => go()),
      gap(6),
      hint('The number is printed under the bars.'),
      gap(),
      btn('Add to bill', go, bg: ink, fg: Colors.white),
    ]);
  });
}

(double, double) calc(Map<String, dynamic> item, String mode, double v) {
  final price = nn(item['price']);
  if (item['unit'] == 'pc') return (v, r2(v * price));
  if (mode == 'kg') return (v, r2(v * price));
  if (mode == 'g') return (v / 1000, r2(v / 1000 * price));
  return (v / price, r2(v));
}

void loosePicker() {
  final q = TextEditingController();
  sheet('Loose items', (c) {
    return StatefulBuilder(builder: (c, set) {
      final s = q.text.trim().toLowerCase();
      final arr = store.loose.where((i) => s.isEmpty || (i['name'] as String).toLowerCase().contains(s)).toList();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        field('Search items', q, onChanged: (_) => set(() {})),
        gap(),
        arr.isEmpty
            ? emptyBox('No items found', '')
            : listBox(arr
                .map((i) => listRow(
                      left: Text(i['name'] as String, style: ts(16, w: FontWeight.w600)),
                      right: rightCol(money(nn(i['price'])), i['unit'] == 'kg' ? 'per kg' : 'per pc'),
                      onTap: () => looseSheet(i),
                    ))
                .toList()),
        gap(),
        btn('Add new loose item', () => looseItemSheet(null, after: (it) => looseSheet(it))),
      ]);
    });
  });
}

const Map<String, List<num>> chipVals = {
  'kg': [0.25, 0.5, 1, 2, 5],
  'g': [100, 250, 500, 750],
  'rs': [10, 20, 50, 100],
  'pc': [1, 2, 6, 12],
};
const Map<String, String> modeLabels = {'kg': 'How many kilos?', 'g': 'How many grams?', 'rs': 'How many rupees?', 'pc': 'How many pieces?'};

void looseSheet(Map<String, dynamic> item, {Map<String, dynamic>? editLine}) {
  final isKg = item['unit'] == 'kg';
  var mode = isKg ? 'kg' : 'pc';
  final inp = TextEditingController(text: editLine == null ? '' : num3(nn(editLine['qty'])));
  sheet(editLine != null ? 'Change quantity' : 'Enter quantity', (c) {
    return StatefulBuilder(builder: (c, set) {
      final v = parseNum(inp.text);
      final cr = (v != null && v > 0) ? calc(item, mode, v) : null;
      void done() {
        if (cr == null) {
          toast('Enter quantity', warn: true);
          return;
        }
        if (editLine != null) {
          editLine['qty'] = cr.$1;
          editLine['amount'] = cr.$2;
        } else {
          store.bill.add({
            'id': uid(), 'kind': 'loose', 'ref': item['id'], 'name': item['name'],
            'qty': cr.$1, 'unit': item['unit'], 'rate': nn(item['price']), 'amount': cr.$2,
          });
        }
        store.save();
        closeAll();
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(child: Text(item['name'] as String, style: ts(20, w: FontWeight.w600))),
          Text('${money(nn(item['price']))} / ${isKg ? 'kg' : 'pc'}', style: ts(16, w: FontWeight.w700, c: goldDeep)),
        ]),
        gap(),
        if (isKg) ...[
          seg([['kg', 'Kilo'], ['g', 'Gram'], ['rs', 'Rupees (₹)']], mode, (m) {
            set(() {
              mode = m;
              inp.text = '';
            });
          }, active: gold, activeFg: ink),
          gap(),
        ],
        field(modeLabels[mode]!, inp, kt: const TextInputType.numberWithOptions(decimal: true), big: true, autofocus: true, onChanged: (_) => set(() {}), onSubmit: (_) => done()),
        gap(),
        Wrap(
          spacing: 8,
          children: chipVals[mode]!
              .map((x) => chip('${num3(x.toDouble())}${mode == 'rs' ? ' ₹' : ''}', () {
                    inp.text = num3(x.toDouble());
                    set(() {});
                  }))
              .toList(),
        ),
        gap(),
        SizedBox(
          height: 36,
          child: Center(
            child: cr == null
                ? const SizedBox()
                : Text.rich(TextSpan(children: [
                    const TextSpan(text: '= '),
                    TextSpan(text: money(cr.$2), style: ts(26, w: FontWeight.w700)),
                    TextSpan(text: ' · ${qtyLabel(cr.$1, item['unit'] as String)}'),
                  ], style: ts(17, c: muted))),
          ),
        ),
        gap(),
        btn('OK', done),
      ]);
    });
  });
}

void looseItemSheet(Map<String, dynamic>? item, {void Function(Map<String, dynamic>)? after}) {
  var unit = item != null ? item['unit'] as String : 'kg';
  final n1 = TextEditingController(text: item != null ? item['name'] as String : '');
  final n2 = TextEditingController(text: item != null ? num3(nn(item['price'])) : '');
  sheet(item != null ? 'Edit item' : 'New loose item', (c) {
    return StatefulBuilder(builder: (c, set) {
      void sv() {
        final name = n1.text.trim();
        final price = parseNum(n2.text);
        if (name.isEmpty) {
          toast('Enter name', warn: true);
          return;
        }
        if (price == null || price <= 0) {
          toast('Enter a valid price', warn: true);
          return;
        }
        Map<String, dynamic> it;
        if (item != null) {
          item['name'] = name;
          item['price'] = price;
          item['unit'] = unit;
          it = item;
        } else {
          it = {'id': uid(), 'name': name, 'price': price, 'unit': unit};
          store.loose.add(it);
        }
        store.save();
        Navigator.of(c).pop();
        toast('Saved');
        after?.call(it);
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        field('Item name', n1, autofocus: item == null),
        gap(),
        seg([['kg', 'Price per kg'], ['pc', 'Price per pc']], unit, (u) => set(() => unit = u), active: gold, activeFg: ink),
        gap(),
        field(unit == 'kg' ? 'Price per kg (₹)' : 'Price per pc (₹)', n2, kt: const TextInputType.numberWithOptions(decimal: true), onSubmit: (_) => sv()),
        gap(),
        btn('Save', sv),
        if (item != null) ...[
          gap(8),
          ArmBtn('Delete this item', () {
            store.loose.remove(item);
            store.save();
            Navigator.of(c).pop();
          }),
        ],
      ]);
    });
  });
}

Future<String?> scanOnce() {
  final mc = MobileScannerController(facing: CameraFacing.back);
  var done = false;
  return sheet<String>('Scan barcode', (c) {
    return SizedBox(
      height: 320,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: MobileScanner(
          controller: mc,
          onDetect: (cap) {
            if (done) return;
            for (final b in cap.barcodes) {
              final v = b.rawValue;
              if (v != null && v.isNotEmpty) {
                done = true;
                Navigator.of(c).pop(v);
                break;
              }
            }
          },
        ),
      ),
    );
  }).whenComplete(() => Future.delayed(const Duration(milliseconds: 500), mc.dispose));
}

void productSheet(Map<String, dynamic>? p) {
  final c1 = TextEditingController(text: p != null ? p['code'] as String : '');
  final c2 = TextEditingController(text: p != null ? p['name'] as String : '');
  final c3 = TextEditingController(text: p != null ? num3(nn(p['price'])) : '');
  sheet(p != null ? 'Edit item' : 'New item', (c) {
    void sv() {
      final code = c1.text.trim(), name = c2.text.trim(), price = parseNum(c3.text);
      if (code.isEmpty) {
        toast('Enter barcode', warn: true);
        return;
      }
      if (name.isEmpty) {
        toast('Enter name', warn: true);
        return;
      }
      if (price == null || price < 0) {
        toast('Enter a valid price', warn: true);
        return;
      }
      Map<String, dynamic>? t = p;
      t ??= store.products.cast<Map<String, dynamic>?>().firstWhere((x) => x!['code'] == code, orElse: () => null);
      if (t != null) {
        t['code'] = code;
        t['name'] = name;
        t['price'] = price;
      } else {
        store.products.add({'code': code, 'name': name, 'price': price});
      }
      store.save();
      Navigator.of(c).pop();
      toast('Saved');
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: field('Barcode number', c1, kt: TextInputType.number)),
        const SizedBox(width: 8),
        SizedBox(
          width: 52,
          height: 52,
          child: Material(
            color: gold,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                final v = await scanOnce();
                if (v != null) c1.text = v;
              },
              child: const Icon(Icons.qr_code_scanner, color: ink),
            ),
          ),
        ),
      ]),
      gap(),
      field('Item name', c2),
      gap(),
      field('Price (₹)', c3, kt: const TextInputType.numberWithOptions(decimal: true), onSubmit: (_) => sv()),
      gap(),
      btn('Save', sv, bg: ink, fg: Colors.white),
      if (p != null && store.products.contains(p)) ...[
        gap(8),
        ArmBtn('Delete this item', () {
          store.products.remove(p);
          store.save();
          Navigator.of(c).pop();
        }),
      ],
    ]);
  });
}

void finalSheet() {
  final s = store.sum;
  final fa = TextEditingController(text: num3(store.finalAmt));
  final down = (s / 10).floor() * 10;
  final d5 = (s / 5).floor() * 5;
  sheet('Final amount', (c) {
    return StatefulBuilder(builder: (c, set) {
      final v = parseNum(fa.text);
      void sv() {
        if (v == null || v < 0) {
          toast('Enter a valid amount', warn: true);
          return;
        }
        store.d['discount'] = r2(s - v);
        store.save();
        Navigator.of(c).pop();
      }

      final chips = <List<dynamic>>[
        ['Full ${money(s)}', s],
      ];
      if (down > 0 && down != s) chips.add(['Round to 10: ${money(down)}', down.toDouble()]);
      if (d5 > 0 && d5 != s && d5 != down) chips.add(['Round to 5: ${money(d5)}', d5.toDouble()]);
      String prev = '';
      if (v != null && v >= 0) {
        final dd = r2(s - v);
        prev = dd > 0 ? 'Discount ${money(dd)}' : (dd < 0 ? 'Extra ${money(-dd)}' : 'No discount');
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: hint('Bill total: ${money(s)}')),
        gap(),
        field('Final bill amount (₹)', fa, kt: const TextInputType.numberWithOptions(decimal: true), big: true, autofocus: true, onChanged: (_) => set(() {}), onSubmit: (_) => sv()),
        gap(),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: chips
              .map((x) => chip(x[0] as String, () {
                    fa.text = num3(x[1] as double);
                    set(() {});
                  }))
              .toList(),
        ),
        gap(),
        Center(child: Text(prev, style: ts(17, c: muted))),
        gap(),
        btn('Save', sv, bg: ink, fg: Colors.white),
      ]);
    });
  });
}

void onlineSheet() {
  final amt = store.finalAmt;
  if (!(amt > 0)) {
    toast('Amount is 0', warn: true);
    return;
  }
  if (store.upi.isEmpty) {
    upiSetupSheet();
    return;
  }
  final payee = store.payee.isEmpty ? store.shopName : store.payee;
  final url = 'upi://pay?pa=${store.upi}&pn=${Uri.encodeComponent(payee)}&am=${amt.toStringAsFixed(2)}&cu=INR&tn=Bill';
  sheet('Online payment', (c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: Text(money(amt), style: ts(42, w: FontWeight.w700))),
      gap(),
      Center(
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: lineC), borderRadius: BorderRadius.circular(16)),
          child: QrImageView(data: url, size: 250, backgroundColor: Colors.white),
        ),
      ),
      gap(),
      hint('Customer scans this QR to pay\nTap the button only after the money arrives\n${store.upi}', a: TextAlign.center),
      gap(),
      btn('Payment received', () {
        final s = store.finalizeSale('online', '');
        closeAll();
        showReceipt(s, true);
      }, bg: ink, fg: Colors.white),
    ]);
  });
}

void upiSetupSheet() {
  final u = TextEditingController();
  sheet('Add your UPI ID', (c) {
    void sv() {
      final v = u.text.trim();
      if (!validUpi(v)) {
        toast('UPI ID looks invalid', warn: true);
        return;
      }
      store.shop['upi'] = v;
      store.save();
      Navigator.of(c).pop();
      onlineSheet();
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      hint('Set your UPI ID once so QR payments reach your account. It stays only on this phone.'),
      gap(),
      field('UPI ID (like name@bank)', u, hint: '9876543210@upi', autofocus: true, onSubmit: (_) => sv()),
      gap(),
      btn('Save and make QR', sv, bg: ink, fg: Colors.white),
    ]);
  });
}

void udhaarSheet() {
  final names = <String>[];
  for (final e in store.ledger) {
    if (!names.contains(e['name'])) names.add(e['name'] as String);
  }
  final u = TextEditingController();
  sheet('Add to Udhaar', (c) {
    void go() {
      final v = u.text.trim();
      if (v.isEmpty) {
        toast('Enter customer name', warn: true);
        return;
      }
      final s = store.finalizeSale('udhaar', v);
      closeAll();
      showReceipt(s, true);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: Text(money(store.finalAmt), style: ts(36, w: FontWeight.w700))),
      gap(),
      field('Customer name', u, autofocus: true, onSubmit: (_) => go()),
      if (names.isNotEmpty) ...[
        gap(),
        Wrap(spacing: 8, children: names.take(8).map((n) => chip(n, () => u.text = n)).toList()),
      ],
      gap(),
      btn('Add to Udhaar', go, bg: ink, fg: Colors.white),
    ]);
  });
}

const Map<String, String> modeName = {'cash': 'Cash', 'online': 'Online', 'udhaar': 'Udhaar'};
const Map<String, Color> modeColor = {'cash': goldDeep, 'online': ink, 'udhaar': plum};

String receiptText(Map<String, dynamic> s) {
  final t = <String>[store.shopName, fmtDate(s['ts'] as int), '------------------'];
  for (final i in (s['items'] as List)) {
    t.add('${i['name']}  ${qtyLabel(nn(i['qty']), i['unit'] as String)}  ${money(nn(i['amount']))}');
  }
  t.add('------------------');
  final dd = r2(nn(s['total']) - nn(s['final']));
  if (dd != 0) t.add('Total: ${money(nn(s['total']))}  Discount: ${money(dd)}');
  final cust = (s['customer'] as String?) ?? '';
  t.add('Amount due: ${money(nn(s['final']))} (${modeName[s['mode']]}${cust.isNotEmpty ? ' - $cust' : ''})');
  t.add('Thank you!');
  return t.join('\n');
}

void showReceipt(Map<String, dynamic> s, bool fresh) {
  final txt = receiptText(s);
  final dd = r2(nn(s['total']) - nn(s['final']));
  sheet(fresh ? 'Bill saved' : 'Bill', (c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: lineC), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Text(store.shopName, style: ts(21, w: FontWeight.w700))),
          Center(child: Text(fmtDate(s['ts'] as int), style: ts(13, c: muted))),
          gap(8),
          ...(s['items'] as List).map((i) => Container(
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: lineC))),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i['name'] as String, style: ts(15)),
                    Text(qtyLabel(nn(i['qty']), i['unit'] as String), style: ts(12, c: muted)),
                  ])),
                  Text(money(nn(i['amount'])), style: ts(15)),
                ]),
              )),
          if (dd != 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(dd > 0 ? 'Discount' : 'Extra', style: ts(15, c: plum)),
                Text('${dd > 0 ? '−' : '+'}${money(dd.abs())}', style: ts(15, c: plum)),
              ]),
            ),
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.only(top: 8),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: ink, width: 1.5))),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('Total', style: ts(24, w: FontWeight.w700)),
              Text(money(nn(s['final'])), style: ts(24, w: FontWeight.w700)),
            ]),
          ),
          gap(6),
          Center(
            child: Text(
              '${modeName[s['mode']]}${((s['customer'] as String?) ?? '').isNotEmpty ? ' · ${s['customer']}' : ''}',
              style: ts(14, w: FontWeight.w600, c: modeColor[s['mode']] ?? ink),
            ),
          ),
        ]),
      ),
      gap(),
      Row(children: [
        Expanded(child: btn('Send / Share', () => Share.share(txt), size: 16)),
        const SizedBox(width: 8),
        Expanded(
          child: btnOutline('Copy text', () {
            Clipboard.setData(ClipboardData(text: txt));
            toast('Bill text copied');
          }),
        ),
      ]),
      if (fresh) ...[gap(), btn('New bill', () => Navigator.of(c).pop(), bg: ink, fg: Colors.white)],
    ]);
  });
}

void custSheet(String name) {
  final ents = store.ledger.where((e) => e['name'] == name).toList()..sort((a, b) => (b['ts'] as int).compareTo(a['ts'] as int));
  final bal = r2(ents.fold<double>(0, (a, e) => a + nn(e['amt'])));
  final pay = TextEditingController();
  sheet(name, (c) {
    void go() {
      final v = parseNum(pay.text);
      if (v == null || v <= 0) {
        toast('Enter amount', warn: true);
        return;
      }
      if (v > bal + 0.001) {
        toast('Cannot be more than the due amount', warn: true);
        return;
      }
      store.ledger.add({'id': uid(), 'ts': DateTime.now().millisecondsSinceEpoch, 'name': name, 'amt': -r2(v), 'note': 'Payment'});
      store.save();
      Navigator.of(c).pop();
      toast('Recorded');
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: Text(money(bal), style: ts(42, w: FontWeight.w700, c: plum))),
      Center(child: hint('Due now')),
      gap(),
      field('Amount received (₹)', pay, kt: const TextInputType.numberWithOptions(decimal: true), big: true, onSubmit: (_) => go()),
      gap(),
      Align(alignment: Alignment.centerLeft, child: chip('Full ${money(bal)}', () => pay.text = num3(bal))),
      gap(),
      btn('Mark received', go, bg: ink, fg: Colors.white),
      gap(),
      listBox(ents.take(15).map((e) {
        final a = nn(e['amt']);
        return listRow(
          left: leftCol(a > 0 ? 'Udhaar' : 'Received', fmtDate(e['ts'] as int)),
          right: Text('${a > 0 ? '' : '−'}${money(a.abs())}', style: ts(17, w: FontWeight.w700, c: a > 0 ? plum : ink)),
        );
      }).toList()),
    ]);
  });
}

/* ---------- ITEMS TAB ---------- */
class ItemsTab extends StatefulWidget {
  const ItemsTab({super.key});
  @override
  State<ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends State<ItemsTab> {
  String view = 'code';
  final q = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (c, _) {
        final s = q.text.trim().toLowerCase();
        final isCode = view == 'code';
        final arr = (isCode ? store.products : store.loose)
            .where((x) => s.isEmpty || (x['name'] as String).toLowerCase().contains(s) || ((x['code'] as String?) ?? '').contains(s))
            .toList();
        return ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 24), children: [
          seg([['code', 'Barcode items'], ['loose', 'Loose (kg / pc)']], view, (v) => setState(() => view = v), active: isCode ? ink : gold, activeFg: isCode ? Colors.white : ink),
          gap(),
          if (store.demoItems)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(color: const Color(0xFFFBEBB8), border: Border.all(color: gold, width: 1.5), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(child: Text('These are sample items and prices. Put your own prices or delete them.', style: ts(14))),
                TextButton(
                  onPressed: () {
                    store.d['demoItems'] = false;
                    store.save();
                  },
                  child: Text('OK', style: ts(13, w: FontWeight.w600)),
                ),
              ]),
            ),
          field('Search items', q, onChanged: (_) => setState(() {})),
          gap(),
          if (arr.isEmpty)
            emptyBox(s.isNotEmpty ? 'Nothing found' : 'No items yet',
                isCode ? 'Save the barcode and price first. Next time you scan, the name and price come up on their own.' : 'Add items you sell by weight or by piece here, with their price.')
          else
            listBox(arr
                .map((x) => isCode
                    ? listRow(
                        left: leftCol(x['name'] as String, x['code'] as String),
                        right: rightCol(money(nn(x['price'])), null),
                        onTap: () => productSheet(x),
                      )
                    : listRow(
                        left: Text(x['name'] as String, style: ts(16, w: FontWeight.w600)),
                        right: rightCol(money(nn(x['price'])), x['unit'] == 'kg' ? 'per kg' : 'per pc'),
                        onTap: () => looseItemSheet(x),
                      ))
                .toList()),
          gap(),
          btn(isCode ? 'Add new barcode item' : 'Add new loose item', () => isCode ? productSheet(null) : looseItemSheet(null),
              bg: isCode ? ink : gold, fg: isCode ? Colors.white : ink),
        ]);
      },
    );
  }
}

/* ---------- LEDGER TAB ---------- */
class LedgerTab extends StatelessWidget {
  const LedgerTab({super.key});

  Widget tile(String label, String value, {Color c = ink, bool big = false, Color? bg, double size = 24}) => Container(
        width: big ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: bg ?? surf, border: Border.all(color: bg ?? lineC), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: ts(12, c: muted == c ? muted : (bg != null ? ink : muted))),
          Text(value, style: ts(size, w: FontWeight.w700, c: c)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (c, _) {
        final today = store.sales.where((s) => store.counts(s['ts'] as int)).toList();
        final by = <String, double>{'cash': 0, 'online': 0, 'udhaar': 0};
        for (final s in today) {
          by[s['mode'] as String] = (by[s['mode']] ?? 0) + nn(s['final']);
        }
        final tot = by['cash']! + by['online']! + by['udhaar']!;
        final bal = store.balances();
        final owed = bal.fold<double>(0, (a, x) => a + x.value);
        return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          h3('Hisaab for today'),
          gap(8),
          tile('Total sales · ${today.length} bills', money(tot), big: true, bg: gold, size: 34),
          gap(8),
          Row(children: [
            Expanded(child: tile('Cash', money(by['cash']!), c: goldDeep)),
            const SizedBox(width: 8),
            Expanded(child: tile('Online', money(by['online']!))),
          ]),
          gap(8),
          tile('Udhaar (today)', money(by['udhaar']!), c: plum, big: true, size: 26),
          h3('Udhaar ledger · Total due ${money(owed)}'),
          gap(8),
          if (bal.isEmpty)
            emptyBox('No udhaar pending', '')
          else
            listBox(bal.map((x) => listRow(left: Text(x.key, style: ts(16, w: FontWeight.w600)), right: Text(money(x.value), style: ts(17, w: FontWeight.w700, c: plum)), onTap: () => custSheet(x.key))).toList()),
          h3('Past bills'),
          gap(8),
          if (store.sales.isEmpty)
            emptyBox('No bills yet', '')
          else
            listBox(store.sales.take(25).map((s) {
              final cust = (s['customer'] as String?) ?? '';
              return listRow(
                left: leftCol('${(s['items'] as List).length} items${cust.isNotEmpty ? ' · $cust' : ''}', '${fmtDate(s['ts'] as int)} · ${modeName[s['mode']]}'),
                right: Text(money(nn(s['final'])), style: ts(17, w: FontWeight.w700)),
                onTap: () => showReceipt(s, false),
              );
            }).toList()),
          h3('Clean up'),
          gap(8),
          hint("Today's total starts from zero by itself every new day. Use these only when you want to do it by hand."),
          gap(8),
          ArmBtnSoft("Reset today's total (keep bills)", () {
            store.d['dayStart'] = DateTime.now().millisecondsSinceEpoch;
            store.save();
            toast("Today's total reset. Bills are kept.");
          }),
          gap(8),
          ArmBtn('Delete all bill history', () {
            store.d['sales'] = <Map<String, dynamic>>[];
            store.d['dayStart'] = 0;
            store.save();
            toast('All bill history deleted');
          }),
          gap(8),
          hint('Udhaar balances stay safe. Deleting bill history does not remove them.'),
        ]);
      },
    );
  }
}

class ArmBtnSoft extends StatefulWidget {
  final String label;
  final VoidCallback onGo;
  const ArmBtnSoft(this.label, this.onGo, {super.key});
  @override
  State<ArmBtnSoft> createState() => _ArmBtnSoftState();
}

class _ArmBtnSoftState extends State<ArmBtnSoft> {
  bool armed = false;
  Timer? t;
  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return btnOutline(armed ? 'Sure? Tap again' : widget.label, () {
      if (!armed) {
        setState(() => armed = true);
        t = Timer(const Duration(milliseconds: 3500), () {
          if (mounted) setState(() => armed = false);
        });
      } else {
        setState(() => armed = false);
        widget.onGo();
      }
    });
  }
}

/* ---------- SETTINGS TAB ---------- */
class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final s1 = TextEditingController(text: store.shopName);
  final s2 = TextEditingController(text: store.upi);
  final s3 = TextEditingController(text: store.payee);

  void reload() {
    s1.text = store.shopName;
    s2.text = store.upi;
    s3.text = store.payee;
  }

  void restoreSheet() {
    final t = TextEditingController();
    sheet('Restore backup', (c) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        hint('Paste the backup text you saved earlier.'),
        gap(),
        field('Backup text', t, lines: 6),
        gap(),
        btn('Restore', () {
          try {
            final o = jsonDecode(t.text.trim());
            if (o is! Map<String, dynamic> || o['products'] is! List || o['loose'] is! List) throw 0;
            store.d = o;
            store.fix();
            store.save();
            reload();
            setState(() {});
            Navigator.of(c).pop();
            toast('Backup restored');
          } catch (_) {
            toast('This is not a valid backup', warn: true);
          }
        }, bg: ink, fg: Colors.white),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
      h3('Shop'),
      gap(8),
      field('Shop name', s1),
      h3('Payment (QR)'),
      gap(8),
      field('Your UPI ID', s2, hint: '9876543210@upi'),
      gap(4),
      hint('Customer QR payments will go to the account linked to this UPI ID.'),
      gap(),
      field('Name shown on QR', s3, hint: 'Leave empty to use the shop name'),
      gap(),
      btn('Save', () {
        final name = s1.text.trim(), upi = s2.text.trim(), pn = s3.text.trim();
        if (name.isEmpty) {
          toast('Enter shop name', warn: true);
          return;
        }
        if (upi.isNotEmpty && !validUpi(upi)) {
          toast('UPI ID looks invalid', warn: true);
          return;
        }
        store.shop['name'] = name;
        store.shop['upi'] = upi;
        store.shop['payee'] = pn;
        store.save();
        toast('Saved');
      }, bg: ink, fg: Colors.white),
      h3('Backup'),
      gap(8),
      hint('Data stays on this phone. If you uninstall the app it is erased, so save a backup once in a while (send it to yourself on WhatsApp).'),
      gap(8),
      Row(children: [
        Expanded(child: btnOutline('Save backup', () => Share.share(jsonEncode(store.d), subject: 'Store backup'))),
        const SizedBox(width: 8),
        Expanded(child: btnOutline('Restore backup', restoreSheet)),
      ]),
      gap(8),
      ArmBtn('Erase all data', () {
        final n = seed();
        n['bill'] = <Map<String, dynamic>>[];
        n['demoBill'] = false;
        n['demoItems'] = false;
        n['products'] = <Map<String, dynamic>>[];
        n['loose'] = <Map<String, dynamic>>[];
        store.d = n;
        store.save();
        reload();
        setState(() {});
        toast('All data erased');
      }),
    ]);
  }
}
