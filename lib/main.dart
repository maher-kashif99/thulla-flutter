import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ---------- Design tokens (approved mockup) ----------
const kPurpleDeep = Color(0xFF1B0538);
const kPurple = Color(0xFF3B0A7A);
const kPurpleBright = Color(0xFF6D28D9);
const kRoyalBlue = Color(0xFF1E3A8A);
const kGold = Color(0xFFFFC81F);
const kGoldDark = Color(0xFFB8860B);
const kGreenBtn = Color(0xFF58C400);
const kBlueBtn = Color(0xFF1E90FF);

// ---------- Game engine (ported from game-engine.js) ----------
const suits = ['S', 'H', 'C', 'D'];
const ranks = ['A','K','Q','J','10','9','8','7','6','5','4','3','2'];
const values = {'A':14,'K':13,'Q':12,'J':11,'10':10,'9':9,'8':8,'7':7,'6':6,'5':5,'4':4,'3':3,'2':2};
const glyph = {'S':'♠','H':'♥','C':'♣','D':'♦'};
String suitOf(String c) => c.split('-')[0];
String rankOf(String c) => c.split('-')[1];
int valueOf(String c) => values[rankOf(c)]!;
List<String> sortHand(List<String> h) {
  final x = List<String>.from(h);
  x.sort((a, b) {
    final s = suits.indexOf(suitOf(a)) - suits.indexOf(suitOf(b));
    return s != 0 ? s : valueOf(b) - valueOf(a);
  });
  return x;
}

class GPlayer {
  String id, name; List<String> hand; bool out; int finish;
  GPlayer(this.id, this.name, [List<String>? h]) : hand = h ?? [], out = false, finish = 0;
  Map<String, dynamic> toJson() => {'id':id,'name':name,'hand':hand,'out':out,'finish':finish};
  static GPlayer fromJson(Map m) {
    final p = GPlayer(m['id'] ?? '', m['name'] ?? '',
        (m['hand'] as List? ?? []).map((e) => e.toString()).toList());
    p.out = m['out'] == true; p.finish = (m['finish'] as num? ?? 0).toInt();
    return p;
  }
}

class Game {
  String status = 'playing';
  List<GPlayer> players = [];
  List<Map<String, String>> trick = [], lastTrick = [];
  int leader = 0, turn = 0, trickNo = 1, version = 0;
  List<String> waste = [], finishOrder = [];
  String? bhabhi; String event = '';
  Game();
  Map<String, dynamic> toJson() => {
    'status':status,'players':players.map((p)=>p.toJson()).toList(),
    'trick':trick,'lastTrick':lastTrick,'leader':leader,'turn':turn,
    'trickNo':trickNo,'waste':waste,'finishOrder':finishOrder,
    'bhabhi':bhabhi,'event':event,'version':version,
  };
  static Game fromJson(Map m) {
    final g = Game();
    g.status = m['status'] ?? 'playing';
    g.players = (m['players'] as List? ?? []).map((e)=>GPlayer.fromJson(e as Map)).toList();
    List<Map<String,String>> conv(dynamic v) => (v as List? ?? [])
        .map((e)=>{'pid':(e as Map)['pid'].toString(),'card':e['card'].toString()}).toList();
    g.trick = conv(m['trick']); g.lastTrick = conv(m['lastTrick']);
    g.leader = (m['leader'] as num? ?? 0).toInt();
    g.turn = (m['turn'] as num? ?? 0).toInt();
    g.trickNo = (m['trickNo'] as num? ?? 1).toInt();
    g.version = (m['version'] as num? ?? 0).toInt();
    g.waste = (m['waste'] as List? ?? []).map((e)=>e.toString()).toList();
    g.finishOrder = (m['finishOrder'] as List? ?? []).map((e)=>e.toString()).toList();
    g.bhabhi = m['bhabhi']?.toString();
    g.event = m['event']?.toString() ?? '';
    return g;
  }
}

final _rng = Random();
Game startGame(List<Map<String,String>> ps) {
  if (ps.length < 2 || ps.length > 8) throw Exception('Thulla needs 2-8 players');
  var deck = [for (final s in suits) for (final r in ranks) '$s-$r']..shuffle(_rng);
  if (ps.length == 2) {
    final chosen = ['S-A', ...deck.where((c)=>c!='S-A').take(25)];
    deck = deck.where(chosen.contains).toList()..shuffle(_rng);
  }
  final g = Game();
  g.players = ps.map((p)=>GPlayer(p['id']!, p['name']!)).toList();
  for (var i = 0; i < deck.length; i++) g.players[i % g.players.length].hand.add(deck[i]);
  for (final p in g.players) p.hand = sortHand(p.hand);
  g.leader = g.players.indexWhere((p)=>p.hand.contains('S-A'));
  g.turn = g.leader;
  g.event = '${g.players[g.leader].name} has the Ace of Spades and starts';
  g.version = DateTime.now().millisecondsSinceEpoch;
  return g;
}
List<GPlayer> active(Game g) => g.players.where((p)=>!p.out).toList();
String? ledSuit(Game g) => g.trick.isEmpty ? null : suitOf(g.trick.first['card']!);
List<String> legalCards(Game g, String pid) {
  if (g.status != 'playing') return [];
  final idx = g.players.indexWhere((p)=>p.id==pid);
  if (idx < 0 || idx != g.turn) return [];
  final hand = g.players[idx].hand;
  if (g.trickNo == 1 && g.trick.isEmpty) return ['S-A'];
  if (g.trick.isEmpty) return List.from(hand);
  final follow = hand.where((c)=>suitOf(c)==ledSuit(g)).toList();
  return follow.isNotEmpty ? follow : List.from(hand);
}
int _nextActive(Game g, int from, List<String> played) {
  for (var step = 1; step <= g.players.length; step++) {
    final idx = (from + step) % g.players.length;
    if (!g.players[idx].out && !played.contains(g.players[idx].id)) return idx;
  }
  return -1;
}
void _markOut(Game g, GPlayer p) {
  if (!p.out && p.hand.isEmpty) { p.out = true; p.finish = g.finishOrder.length + 1; g.finishOrder.add(p.id); }
}
bool _checkEnd(Game g) {
  final a = active(g);
  if (a.length == 1) {
    g.status = 'finished'; g.bhabhi = a.first.id;
    final end = '${a.first.name} is the Bhabhi!';
    g.event = g.event.startsWith('Thulla!') ? '${g.event} — $end' : end;
    return true;
  }
  return false;
}
Game _resolve(Game g, String kind) {
  final led = ledSuit(g);
  final ledPlays = g.trick.where((t)=>suitOf(t['card']!)==led).toList();
  var highest = ledPlays.first;
  for (final t in ledPlays) if (valueOf(t['card']!) > valueOf(highest['card']!)) highest = t;
  final highestIdx = g.players.indexWhere((p)=>p.id==highest['pid']);
  final trickCards = g.trick.map((t)=>t['card']!).toList();
  var leaderIdx = kind == 'first' ? g.leader : highestIdx;
  final leader = g.players[leaderIdx];
  void markExcept() {
    for (final t in g.trick) {
      if (t['pid'] == leader.id) continue;
      _markOut(g, g.players.firstWhere((p)=>p.id==t['pid']));
    }
  }
  if (kind == 'thulla') {
    leader.hand = sortHand([...leader.hand, ...trickCards]);
    g.event = 'Thulla! ${leader.name} picks up ${trickCards.length} cards';
    markExcept();
  } else {
    g.event = kind == 'first'
        ? 'First trick discarded. ${leader.name} leads'
        : '${leader.name} played the highest card and leads';
    String? drew;
    if (leader.hand.isEmpty && active(g).length > 1) {
      final pool = g.waste.isNotEmpty ? g.waste : trickCards;
      drew = pool.removeAt(_rng.nextInt(pool.length));
      leader.hand = [drew];
      g.event = '${leader.name} cannot leave yet — draws a card and leads';
    }
    g.waste = [...g.waste, ...trickCards.where((c)=>c!=drew)];
    markExcept();
  }
  g.lastTrick = List.from(g.trick); g.trick = []; g.trickNo++;
  if (_checkEnd(g)) return g;
  if (leader.out) leaderIdx = _nextActive(g, leaderIdx, []);
  g.leader = leaderIdx; g.turn = leaderIdx;
  return g;
}
Game playCard(Game g, String pid, String card) {
  if (!legalCards(g, pid).contains(card)) throw Exception('Illegal move: $card');
  final idx = g.players.indexWhere((p)=>p.id==pid);
  final player = g.players[idx];
  if (g.trick.isEmpty) g.lastTrick = [];
  player.hand.remove(card);
  g.trick.add({'pid':pid,'card':card});
  g.version++;
  final isThulla = g.trick.length > 1 && suitOf(card) != ledSuit(g);
  if (g.trickNo == 1) {
    if (g.trick.length >= active(g).length) return _resolve(g, 'first');
  } else if (isThulla) {
    return _resolve(g, 'thulla');
  } else if (g.trick.length >= active(g).length) {
    return _resolve(g, 'clean');
  }
  g.turn = _nextActive(g, idx, g.trick.map((t)=>t['pid']!).toList());
  const names = {'S':'Spades','H':'Hearts','D':'Diamonds','C':'Clubs'};
  g.event = '${player.name} played ${rankOf(card)} of ${names[suitOf(card)]}';
  return g;
}
String botChoose(Game g, String pid, String level) {
  final legal = legalCards(g, pid);
  if (legal.isEmpty) return '';
  if (level == 'easy' && _rng.nextDouble() < 0.6) return legal[_rng.nextInt(legal.length)];
  if (level == 'medium' && _rng.nextDouble() < 0.25) return legal[_rng.nextInt(legal.length)];
  final me = g.players.firstWhere((p)=>p.id==pid);
  if (g.trick.isEmpty) {
    // Lead low from longest suit, avoid Ace/King early
    final counts = <String,int>{};
    for (final c in me.hand) counts[suitOf(c)] = (counts[suitOf(c)] ?? 0) + 1;
    var pool = legal.where((c)=>valueOf(c) <= 11).toList();
    if (pool.isEmpty || me.hand.length <= 3) pool = List.from(legal);
    pool.sort((a,b){
      final d = (counts[suitOf(b)] ?? 0) - (counts[suitOf(a)] ?? 0);
      return d != 0 ? d : valueOf(a) - valueOf(b);
    });
    return me.hand.length <= 3 ? (pool..sort((a,b)=>valueOf(b)-valueOf(a))).first : pool.first;
  }
  final led = ledSuit(g);
  final follow = legal.where((c)=>suitOf(c)==led).toList();
  if (follow.isEmpty) {
    // Thulla: dump highest of shortest suit
    final counts = <String,int>{};
    for (final c in me.hand) counts[suitOf(c)] = (counts[suitOf(c)] ?? 0) + 1;
    final pool = List<String>.from(legal)..sort((a,b){
      final d = (counts[suitOf(a)] ?? 0) - (counts[suitOf(b)] ?? 0);
      return d != 0 ? d : valueOf(b) - valueOf(a);
    });
    return pool.first;
  }
  final highest = g.trick.where((t)=>suitOf(t['card']!)==led)
      .map((t)=>valueOf(t['card']!)).reduce(max);
  final under = follow.where((c)=>valueOf(c) < highest).toList()
    ..sort((a,b)=>valueOf(b)-valueOf(a));
  if (under.isNotEmpty) return under.first;
  follow.sort((a,b)=>valueOf(a)-valueOf(b));
  return follow.first;
}

// ---------- Firestore REST ----------
class Fs {
  static const base = 'https://firestore.googleapis.com/v1/projects/thulla-game-11d91/databases/(default)/documents';
  static dynamic enc(dynamic v) {
    if (v == null) return {'nullValue': null};
    if (v is bool) return {'booleanValue': v};
    if (v is int) return {'integerValue': v.toString()};
    if (v is double) return {'doubleValue': v};
    if (v is String) return {'stringValue': v};
    if (v is List) return {'arrayValue': {'values': v.map(enc).toList()}};
    if (v is Map) return {'mapValue': {'fields': v.map((k, val) => MapEntry(k.toString(), enc(val)))}};
    return {'stringValue': v.toString()};
  }
  static dynamic dec(dynamic v) {
    if (v is! Map) return null;
    if (v.containsKey('stringValue')) return v['stringValue'];
    if (v.containsKey('integerValue')) return int.tryParse(v['integerValue'].toString()) ?? 0;
    if (v.containsKey('doubleValue')) return (v['doubleValue'] as num).toDouble();
    if (v.containsKey('booleanValue')) return v['booleanValue'];
    if (v.containsKey('nullValue')) return null;
    if (v.containsKey('arrayValue')) {
      return ((v['arrayValue']['values'] as List?) ?? []).map(dec).toList();
    }
    if (v.containsKey('mapValue')) {
      final f = (v['mapValue']['fields'] as Map?) ?? {};
      return f.map((k, val) => MapEntry(k.toString(), dec(val)));
    }
    return null;
  }
  static Map<String, dynamic> docFields(Map doc) {
    final f = (doc['fields'] as Map?) ?? {};
    return f.map((k, v) => MapEntry(k.toString(), dec(v)));
  }
  static Future<Map<String, dynamic>?> getDoc(String path) async {
    final r = await http.get(Uri.parse('$base/$path'));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw Exception('Server error ${r.statusCode}');
    return docFields(jsonDecode(r.body) as Map);
  }
  static Future<List<Map<String, dynamic>>> list(String col) async {
    final r = await http.get(Uri.parse('$base/$col?pageSize=100'));
    if (r.statusCode != 200) return [];
    final docs = (jsonDecode(r.body)['documents'] as List?) ?? [];
    return docs.map((d) {
      final m = docFields(d as Map);
      m['_id'] = (d['name'] as String).split('/').last;
      return m;
    }).toList();
  }
  static Future<void> setDoc(String path, Map<String, dynamic> data, {bool merge = false}) async {
    var url = '$base/$path';
    if (merge) {
      final q = data.keys.map((k) => 'updateMask.fieldPaths=${Uri.encodeComponent(k)}').join('&');
      url = '$url?$q';
    }
    final r = await http.patch(Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'fields': data.map((k, v) => MapEntry(k, enc(v)))}));
    if (r.statusCode != 200) throw Exception('Save failed ${r.statusCode}');
  }
  static Future<void> deleteDoc(String path) async {
    await http.delete(Uri.parse('$base/$path'));
  }
}
String pinHash(String pin) => sha256.convert(utf8.encode('thulla:$pin')).toString();

// ---------- App state ----------
class Me {
  String id = '', name = '', username = '', photo = '', equipped = '';
  int points = 0, games = 0, wins = 0, bhabhi = 0;
}
final me = Me();
const shopItems = [
  {'id':'frame-royal','name':'Royal Crown Frame','icon':'👑','price':0},
  {'id':'frame-gold','name':'Gold Frame','icon':'🏆','price':50},
  {'id':'avatar-crown','name':'Crown Avatar','icon':'🤴','price':75},
  {'id':'avatar-ninja','name':'Ninja Avatar','icon':'🥷','price':90},
  {'id':'sound-special','name':'Special Thulla Sound','icon':'🔊','price':100},
  {'id':'frame-spider','name':'Spider Frame','icon':'🕷️','price':120},
  {'id':'frame-neon','name':'Neon Frame','icon':'💜','price':150},
  {'id':'avatar-king','name':'King Avatar','icon':'👑','price':150},
  {'id':'avatar-hero','name':'Super Hero Avatar','icon':'🦸','price':160},
  {'id':'avatar-dragon','name':'Dragon Avatar','icon':'🐉','price':180},
  {'id':'frame-diamond','name':'Diamond Frame','icon':'💎','price':200},
  {'id':'avatar-fire','name':'Fire Avatar','icon':'🔥','price':250},
];
Color frameColor(String? eq) {
  switch (eq) {
    case 'frame-neon': return const Color(0xFFA855F7);
    case 'frame-spider': return const Color(0xFFDC2626);
    case 'frame-diamond': return const Color(0xFF22D3EE);
    default: return kGold;
  }
}

void main() => runApp(const ThullaApp());
class ThullaApp extends StatelessWidget {
  const ThullaApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Thulla Game', debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: kPurpleDeep,
      colorScheme: const ColorScheme.dark(primary: kGold, secondary: kPurpleBright),
    ),
    home: const Root(),
  );
}

BoxDecoration bgDecor() => const BoxDecoration(
  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFF4B0E9E), Color(0xFF2A0A5E), Color(0xFF12042E)]),
);
Widget goldAvatar(String name, String? photo, {double size = 56, String? equipped, bool online = false}) {
  final c = frameColor(equipped);
  return Stack(children: [
    Container(
      width: size, height: size,
      decoration: BoxDecoration(shape: BoxShape.circle,
        border: Border.all(color: c, width: 3),
        boxShadow: [BoxShadow(color: c.withOpacity(0.8), blurRadius: 14)],
        gradient: const LinearGradient(colors: [kPurpleBright, kRoyalBlue])),
      child: ClipOval(child: (photo != null && photo.startsWith('http'))
          ? Image.network(photo, fit: BoxFit.cover, errorBuilder: (_, __, ___) =>
              Center(child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                  style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.bold, color: kGold))))
          : Center(child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
              style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.bold, color: kGold)))),
    ),
    if (online) Positioned(right: 0, bottom: 0, child: Container(width: 14, height: 14,
      decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF22C55E),
          border: Border.all(color: Colors.white, width: 2)))),
  ]);
}
Widget glossyBtn(String title, String sub, Color color, IconData icon, VoidCallback onTap) {
  return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(40), child: Container(
    margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 7),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(40),
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [color.withOpacity(0.85), color]),
      border: Border.all(color: kGold, width: 2.5),
      boxShadow: [BoxShadow(color: color.withOpacity(0.6), blurRadius: 16, offset: const Offset(0, 4))]),
    child: Row(children: [
      Container(width: 52, height: 52, decoration: BoxDecoration(shape: BoxShape.circle,
        color: Colors.white24, border: Border.all(color: kGold, width: 2)),
        child: Icon(icon, color: Colors.white, size: 30)),
      const SizedBox(width: 14),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Colors.white)),
        Text(sub, style: const TextStyle(fontSize: 13, color: Color(0xFFFFF3C4))),
      ])),
      const Icon(Icons.play_circle_fill, color: Colors.white, size: 34),
    ]),
  ));
}
void snack(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

class Root extends StatefulWidget { const Root({super.key}); @override State<Root> createState() => _RootState(); }
class _RootState extends State<Root> {
  bool loading = true, loggedIn = false;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    me.id = p.getString('id') ?? '';
    me.name = p.getString('name') ?? '';
    me.username = p.getString('username') ?? '';
    me.equipped = p.getString('equipped') ?? '';
    if (me.id.isEmpty) {
      me.id = 'p${Random().nextInt(1 << 30).toRadixString(36)}';
      await p.setString('id', me.id);
    }
    setState(() { loading = false; loggedIn = me.username.isNotEmpty; });
  }
  @override Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator(color: kGold)));
    return loggedIn
        ? Home(onLogout: () => setState(() => loggedIn = false))
        : Auth(onDone: () => setState(() => loggedIn = true));
  }
}

class Auth extends StatefulWidget {
  final VoidCallback onDone; const Auth({super.key, required this.onDone});
  @override State<Auth> createState() => _AuthState();
}
class _AuthState extends State<Auth> {
  bool register = true, busy = false;
  final nameC = TextEditingController(), userC = TextEditingController(), passC = TextEditingController();
  Future<void> _submit() async {
    final username = userC.text.trim().toLowerCase();
    final pass = passC.text.trim();
    if (!RegExp(r'^[a-z0-9_]{3,16}$').hasMatch(username)) { snack(context, 'Username must be 3-16 characters: lowercase letters, numbers or _'); return; }
    if (pass.length < 4) { snack(context, 'Password must be at least 4 characters'); return; }
    setState(() => busy = true);
    try {
      if (register) {
        if (nameC.text.trim().isEmpty) { snack(context, 'Please enter your name'); return; }
        final existing = await Fs.getDoc('usernames/$username');
        if (existing != null && existing['playerId'] != me.id) {
          snack(context, 'That username is already taken'); return;
        }
        await Fs.setDoc('usernames/$username', {
          'playerId': me.id, 'pinHash': pinHash(pass),
          'createdAt': DateTime.now().millisecondsSinceEpoch});
        me.name = nameC.text.trim(); me.username = username;
      } else {
        final doc = await Fs.getDoc('usernames/$username');
        if (doc == null) { snack(context, 'No account found with that username'); return; }
        if (doc['pinHash'] != pinHash(pass)) { snack(context, 'Incorrect password'); return; }
        me.id = doc['playerId']; me.username = username;
        final p = await Fs.getDoc('players/${me.id}');
        me.name = p?['name'] ?? username;
        me.photo = p?['photo'] ?? '';
        me.equipped = p?['equipped'] ?? '';
        final st = p?['stats'] as Map?;
        if (st != null) {
          me.points = (st['points'] as num? ?? 0).toInt();
          me.games = (st['games'] as num? ?? 0).toInt();
          me.wins = (st['wins'] as num? ?? 0).toInt();
          me.bhabhi = (st['bhabhi'] as num? ?? 0).toInt();
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('id', me.id);
      await prefs.setString('name', me.name);
      await prefs.setString('username', me.username);
      await prefs.setString('equipped', me.equipped);
      widget.onDone();
    } catch (e) {
      snack(context, 'Failed. Please check your connection.');
    } finally { if (mounted) setState(() => busy = false); }
  }
  Widget _field(TextEditingController c, String label, {bool obscure = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
    child: TextField(controller: c, obscureText: obscure,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(labelText: label, labelStyle: const TextStyle(color: kGold),
        filled: true, fillColor: Colors.white10,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: kGold)))),
  );
  @override Widget build(BuildContext context) => Scaffold(body: Container(
    decoration: bgDecor(), child: SafeArea(child: ListView(children: [
      const SizedBox(height: 40),
      const Center(child: Text('👑', style: TextStyle(fontSize: 54))),
      const Center(child: Text('Thulla Game', style: TextStyle(fontSize: 44,
          fontWeight: FontWeight.w900, color: kGold))),
      const Center(child: Text('Bhabhi with friends • 2-8 players',
          style: TextStyle(color: Colors.white70))),
      const SizedBox(height: 28),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        ChoiceChip(label: const Text('Register'), selected: register,
            onSelected: (_) => setState(() => register = true)),
        const SizedBox(width: 12),
        ChoiceChip(label: const Text('Sign In'), selected: !register,
            onSelected: (_) => setState(() => register = false)),
      ]),
      const SizedBox(height: 16),
      if (register) _field(nameC, 'Your name'),
      _field(userC, 'Username'),
      _field(passC, 'Password', obscure: true),
      const SizedBox(height: 14),
      glossyBtn(register ? 'Create Account' : 'Sign In', 'Play with Players Worldwide',
          kGreenBtn, Icons.play_arrow, busy ? () {} : _submit),
      if (!register) const Center(child: Text('Forgot your password? Contact the game admin to reset it.',
          style: TextStyle(color: Colors.white54, fontSize: 12))),
      const SizedBox(height: 30),
      const Center(child: Text('Developed By Maher Kashif Ali Purbana',
          style: TextStyle(color: kGold, fontWeight: FontWeight.bold))),
    ])),
  ));
}

class Home extends StatefulWidget {
  final VoidCallback onLogout; const Home({super.key, required this.onLogout});
  @override State<Home> createState() => _HomeState();
}
class _HomeState extends State<Home> {
  List<Map<String,dynamic>> players = [], rooms = [];
  Timer? timer; int tab = 0;
  @override void initState() {
    super.initState(); _refresh();
    timer = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
  }
  @override void dispose() { timer?.cancel(); super.dispose(); }
  Future<void> _refresh() async {
    try {
      await Fs.setDoc('players/${me.id}', {
        'name': me.name, 'username': me.username, 'photo': me.photo,
        'onlineAt': DateTime.now().millisecondsSinceEpoch,
        'equipped': me.equipped,
        'stats': {'points':me.points,'games':me.games,'wins':me.wins,'bhabhi':me.bhabhi},
      }, merge: true);
      final ps = await Fs.list('players');
      final rs = await Fs.list('rooms');
      if (!mounted) return;
      setState(() {
        players = ps;
        rooms = rs.where((r) => r['status'] == 'lobby').toList();
        final mine = ps.where((p) => p['_id'] == me.id).toList();
        if (mine.isNotEmpty) {
          final st = mine.first['stats'] as Map?;
          if (st != null && (st['points'] as num? ?? 0) > me.points) {
            me.points = (st['points'] as num).toInt();
          }
        }
      });
    } catch (_) {}
  }
  bool _online(Map p) =>
      DateTime.now().millisecondsSinceEpoch - ((p['onlineAt'] as num? ?? 0).toInt()) < 90000;
  Future<void> _createRoom() async {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final code = List.generate(6, (_) => chars[Random().nextInt(chars.length)]).join();
    await Fs.setDoc('rooms/$code', {
      'hostId': me.id, 'hostName': me.name, 'status': 'lobby',
      'players': [{'id':me.id,'name':me.name,'username':me.username,'photo':me.photo}],
      'game': null, 'chat': [], 'emoji': null,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
    if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => RoomScreen(code: code)));
  }
  Future<void> _joinRoom(String code) async {
    final r = await Fs.getDoc('rooms/$code');
    if (r == null) { snack(context, 'Room closed'); return; }
    final ps = (r['players'] as List? ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
    if (!ps.any((p) => p['id'] == me.id)) {
      if (ps.length >= 8) { snack(context, 'Room is full'); return; }
      ps.add({'id':me.id,'name':me.name,'username':me.username,'photo':me.photo});
      await Fs.setDoc('rooms/$code', {'players': ps,
          'updatedAt': DateTime.now().millisecondsSinceEpoch}, merge: true);
    }
    if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => RoomScreen(code: code)));
  }
  void _joinByCode() {
    final c = TextEditingController();
    showDialog(context: context, builder: (_) => AlertDialog(
      backgroundColor: kPurple, title: const Text('Join Room'),
      content: TextField(controller: c, textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(hintText: 'Room code')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(onPressed: () { Navigator.pop(context); _joinRoom(c.text.trim().toUpperCase()); },
            child: const Text('Join')),
      ]));
  }
  void _botsDialog() {
    var count = 3; var level = 'medium';
    showDialog(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
      backgroundColor: kPurple, title: const Text('Play with Bots'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Wrap(spacing: 8, children: [for (var i = 1; i <= 7; i++)
          ChoiceChip(label: Text('$i'), selected: count == i, onSelected: (_) => setS(() => count = i))]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: ['easy','medium','hard'].map((l) =>
          ChoiceChip(label: Text(l[0].toUpperCase() + l.substring(1)),
              selected: level == l, onSelected: (_) => setS(() => level = l))).toList()),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ElevatedButton(onPressed: () {
          Navigator.pop(ctx);
          Navigator.push(context, MaterialPageRoute(
              builder: (_) => BotGame(count: count, level: level)));
        }, child: const Text('Start')),
      ])));
  }
  @override Widget build(BuildContext context) {
    final online = players.where(_online).toList();
    return Scaffold(body: Container(decoration: bgDecor(), child: SafeArea(child: Column(children: [
      // Top bar like mockup: avatar+name+level | coins | settings
      Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 4), child: Row(children: [
        goldAvatar(me.name, me.photo, size: 62, equipped: me.equipped, online: true),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${me.name} 👑', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white)),
          Text('@${me.username} • Level ${(me.points ~/ 500) + 1}',
              style: const TextStyle(color: Color(0xFF7DD3FC), fontSize: 12)),
          const SizedBox(height: 4),
          ClipRRect(borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(value: (me.points % 500) / 500, minHeight: 8,
                backgroundColor: Colors.black38, color: kBlueBtn)),
        ])),
        const SizedBox(width: 8),
        Column(children: [
          Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(20),
                border: Border.all(color: kGold)),
            child: Text('⭐ ${me.points}', style: const TextStyle(color: kGold, fontWeight: FontWeight.bold))),
          const SizedBox(height: 5),
          Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(20),
                border: Border.all(color: kPurpleBright)),
            child: Text('💎 ${me.wins}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
        ]),
        IconButton(icon: const Icon(Icons.settings, color: kGold), onPressed: () async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('username');
          widget.onLogout();
        }),
      ])),
      Expanded(child: ListView(children: [
        const Center(child: Text('👑', style: TextStyle(fontSize: 40))),
        const Center(child: Text('Thulla Game', style: TextStyle(fontSize: 52,
            fontWeight: FontWeight.w900, color: kGold,
            shadows: [Shadow(color: kRoyalBlue, blurRadius: 18)]))),
        const Center(child: Text('♠ A   ♥ A   ♦ K', style: TextStyle(fontSize: 30, color: Colors.white))),
        Row(children: [
          const SizedBox(width: 14),
          Column(children: [
            _sideIcon('🛍️', 'SHOP', () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const ShopScreen())).then((_) => setState(() {}))),
            _sideIcon('🏆', 'LEADERBOARD', () => snack(context, 'Top player: ${players.isEmpty ? me.name : players.first['name']}')),
            _sideIcon('🎁', 'DAILY REWARD', () => snack(context, 'Come back tomorrow for your reward')),
          ]),
          const Spacer(),
          Container(margin: const EdgeInsets.only(right: 16), padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [kPurpleBright, Color(0xFFDB2777)]),
                borderRadius: BorderRadius.circular(16), border: Border.all(color: kGold, width: 2)),
            child: const Text('🎡 LUCKY\nSPIN FREE', textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white))),
        ]),
        glossyBtn('Play Online', 'Play with Players Worldwide', kGreenBtn, Icons.public, _createRoom),
        glossyBtn('Play with Bots', 'Practice & Play Offline', kBlueBtn, Icons.smart_toy, _botsDialog),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: OutlinedButton(onPressed: _joinByCode,
              style: OutlinedButton.styleFrom(side: const BorderSide(color: kGold)),
              child: const Text('Join with Room Code', style: TextStyle(color: kGold)))),
        // Friends Online like mockup
        Container(margin: const EdgeInsets.all(16), padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFF2A0A5E).withOpacity(0.85),
              borderRadius: BorderRadius.circular(20), border: Border.all(color: kPurpleBright)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('Friends Online', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(width: 10),
              Text('● ${online.length} Online', style: const TextStyle(color: Color(0xFF22C55E))),
              const Spacer(),
              IconButton(icon: const Icon(Icons.refresh, color: kGold), onPressed: _refresh),
            ]),
            if (online.isEmpty) const Text('No friends online right now', style: TextStyle(color: Colors.white54)),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
              for (final p in online.take(10)) Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Column(children: [
                  goldAvatar(p['name'] ?? '?', p['photo'], size: 68,
                      equipped: p['equipped'], online: true),
                  const SizedBox(height: 4),
                  Text(p['name'] ?? '', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(height: 4),
                  ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: kGreenBtn,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2)),
                    onPressed: _createRoom, child: const Text('Invite')),
                ])),
            ])),
          ])),
        // Open rooms + players
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Open Rooms (${rooms.length}) • Players ${players.length} registered',
              style: const TextStyle(color: kGold, fontWeight: FontWeight.bold))),
        for (final r in rooms) ListTile(
          leading: const Text('🎴', style: TextStyle(fontSize: 24)),
          title: Text("${r['hostName']}'s room", style: const TextStyle(color: Colors.white)),
          subtitle: Text('${(r['players'] as List? ?? []).length}/8 players',
              style: const TextStyle(color: Colors.white54)),
          trailing: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: kGreenBtn),
              onPressed: () => _joinRoom(r['_id']), child: const Text('Join')),
        ),
        const SizedBox(height: 10),
        const Center(child: Text('Developed By Maher Kashif Ali Purbana',
            style: TextStyle(color: kGold, fontWeight: FontWeight.bold))),
        const SizedBox(height: 14),
      ])),
      // Bottom nav like mockup
      Container(decoration: const BoxDecoration(color: Color(0xFF1B0538),
          border: Border(top: BorderSide(color: kGold))),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
          _nav(Icons.home, 'Home', tab == 0, () => setState(() => tab = 0)),
          _nav(Icons.shopping_cart, 'Shop', tab == 1, () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const ShopScreen())).then((_) => setState(() {}))),
          _nav(Icons.card_giftcard, 'Spin', tab == 2, () => snack(context, 'Lucky Spin coming soon')),
          _nav(Icons.people, 'Friends', tab == 3, _refresh),
          _nav(Icons.emoji_events, 'Leaderboard', tab == 4,
              () => snack(context, 'Wins: ${me.wins} • Games: ${me.games}')),
        ])),
    ]))));
  }
  Widget _sideIcon(String emoji, String label, VoidCallback onTap) => InkWell(onTap: onTap,
    child: Container(width: 86, margin: const EdgeInsets.symmetric(vertical: 5), padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(gradient: const LinearGradient(colors: [kPurpleBright, kRoyalBlue]),
          borderRadius: BorderRadius.circular(14), border: Border.all(color: kGold, width: 1.5)),
      child: Column(children: [
        Text(emoji, style: const TextStyle(fontSize: 26)),
        Text(label, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
      ])));
  Widget _nav(IconData icon, String label, bool sel, VoidCallback onTap) => InkWell(onTap: onTap,
    child: Padding(padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: sel ? kGold : Colors.white70, size: 26),
        Text(label, style: TextStyle(color: sel ? kGold : Colors.white70, fontSize: 11)),
      ])));
}

class ShopScreen extends StatefulWidget { const ShopScreen({super.key}); @override State<ShopScreen> createState() => _ShopState(); }
class _ShopState extends State<ShopScreen> {
  Set<String> owned = {};
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() => owned = (p.getStringList('shop-${me.username}') ?? []).toSet());
    if (me.username == 'kashif99' && !owned.contains('frame-royal')) {
      owned.add('frame-royal'); me.equipped = 'frame-royal'; _save();
    }
  }
  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('shop-${me.username}', owned.toList());
    await p.setString('equipped', me.equipped);
    Fs.setDoc('players/${me.id}', {'equipped': me.equipped,
      'stats': {'points':me.points,'games':me.games,'wins':me.wins,'bhabhi':me.bhabhi}}, merge: true);
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: kPurple, title: const Text('🛍️ Shop & Inventory')),
    body: Container(decoration: bgDecor(), child: ListView(children: [
      Padding(padding: const EdgeInsets.all(16),
        child: Text('⭐ ${me.points} points', style: const TextStyle(fontSize: 20, color: kGold, fontWeight: FontWeight.bold))),
      GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12), childAspectRatio: 1.15,
        children: [for (final it in shopItems) Card(
          color: const Color(0xFF1E3A8A), shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16), side: const BorderSide(color: kGold)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(it['icon'] as String, style: const TextStyle(fontSize: 38)),
            Text(it['name'] as String, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor:
                  me.equipped == it['id'] ? Colors.grey : kGreenBtn),
              onPressed: () {
                final id = it['id'] as String; final price = it['price'] as int;
                if (owned.contains(id)) {
                  me.equipped = id; _save(); setState(() {});
                  snack(context, 'Applied: ${it['name']} ✓');
                } else if (me.points >= price) {
                  me.points -= price; owned.add(id); me.equipped = id; _save(); setState(() {});
                  snack(context, 'Bought & Applied: ${it['name']} ✓');
                } else {
                  snack(context, 'Not enough points. Win games to earn more.');
                }
              },
              child: Text(me.equipped == it['id'] ? 'Equipped ✓'
                  : owned.contains(it['id']) ? 'Equip' : 'Buy • ${it['price']} ⭐')),
          ]))]),
      const Padding(padding: EdgeInsets.all(16),
        child: Text('My Inventory', style: TextStyle(fontSize: 18, color: kGold, fontWeight: FontWeight.bold))),
      if (owned.isEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text('No items yet. Buy a frame or avatar above.', style: TextStyle(color: Colors.white54))),
      for (final it in shopItems.where((i) => owned.contains(i['id'])))
        ListTile(leading: Text(it['icon'] as String, style: const TextStyle(fontSize: 28)),
          title: Text(it['name'] as String, style: const TextStyle(color: Colors.white)),
          trailing: Text(me.equipped == it['id'] ? 'Equipped ✓' : '',
              style: const TextStyle(color: Color(0xFF22C55E)))),
    ])),
  );
}

// ---------- Cards UI ----------
Widget playingCard(String card, {bool playable = false, VoidCallback? onTap, double w = 54}) {
  final red = suitOf(card) == 'H' || suitOf(card) == 'D';
  return InkWell(onTap: playable ? onTap : null, child: Container(
    width: w, height: w * 1.4, margin: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8),
      border: Border.all(color: playable ? kGold : Colors.black26, width: playable ? 2.5 : 1),
      boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2))]),
    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Text(rankOf(card), style: TextStyle(fontSize: w * 0.34, fontWeight: FontWeight.w900,
          color: red ? Colors.red : Colors.black)),
      Text(glyph[suitOf(card)]!, style: TextStyle(fontSize: w * 0.4,
          color: red ? Colors.red : Colors.black)),
    ]),
  ));
}
Widget gameTable(Game g, String myId, void Function(String) onPlay) {
  final myIdx = g.players.indexWhere((p) => p.id == myId);
  final mine = myIdx >= 0 ? g.players[myIdx] : null;
  final legal = legalCards(g, myId);
  final shown = g.trick.isNotEmpty ? g.trick : g.lastTrick;
  return Column(children: [
    Wrap(spacing: 10, alignment: WrapAlignment.center, children: [
      for (final p in g.players) Column(children: [
        goldAvatar(p.name, null, size: 48, online: g.players[g.turn].id == p.id),
        Text('${p.name}\n${p.out ? 'Safe ✓' : '${p.hand.length} cards'}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11,
                color: g.players[g.turn].id == p.id ? kGold : Colors.white)),
      ]),
    ]),
    const SizedBox(height: 10),
    Container(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF14532D), Color(0xFF052E16)]),
          borderRadius: BorderRadius.circular(24), border: Border.all(color: kGold, width: 2)),
      child: Column(children: [
        Text(g.event, textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFFFFF3C4), fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        if (shown.isEmpty) const Text('Table is empty', style: TextStyle(color: Colors.white54)),
        Wrap(alignment: WrapAlignment.center, children: [
          for (final t in shown) Column(children: [
            playingCard(t['card']!, w: 62),
            Text(g.players.firstWhere((p) => p.id == t['pid'], orElse: () => GPlayer('', '')).name,
                style: const TextStyle(color: Colors.white, fontSize: 11)),
          ]),
        ]),
      ])),
    const SizedBox(height: 8),
    if (g.status == 'finished')
      Text('🏆 ${g.event}', style: const TextStyle(fontSize: 20, color: kGold, fontWeight: FontWeight.w900)),
    if (mine != null) ...[
      Text(g.players[g.turn].id == myId ? 'Your turn — tap a card' : 'Waiting for ${g.players[g.turn].name}…',
          style: const TextStyle(color: Colors.white70)),
      Wrap(alignment: WrapAlignment.center, children: [
        for (final c in mine.hand)
          playingCard(c, playable: legal.contains(c), onTap: () => onPlay(c)),
      ]),
    ],
  ]);
}
Future<void> recordResult(Game g) async {
  if (g.status != 'finished') return;
  me.games++;
  final first = g.finishOrder.isNotEmpty && g.finishOrder.first == me.id;
  if (g.bhabhi == me.id) me.bhabhi++;
  else if (first) { me.wins++; me.points += 50; }
  else me.points += 20;
  Fs.setDoc('players/${me.id}', {
    'stats': {'points':me.points,'games':me.games,'wins':me.wins,'bhabhi':me.bhabhi}}, merge: true);
}

// ---------- Online room ----------
class RoomScreen extends StatefulWidget {
  final String code; const RoomScreen({super.key, required this.code});
  @override State<RoomScreen> createState() => _RoomState();
}
class _RoomState extends State<RoomScreen> {
  Map<String, dynamic>? room; Timer? timer; bool recorded = false;
  final chatC = TextEditingController();
  @override void initState() {
    super.initState(); _poll();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
  }
  @override void dispose() { timer?.cancel(); super.dispose(); }
  Future<void> _poll() async {
    try {
      final r = await Fs.getDoc('rooms/${widget.code}');
      if (!mounted) return;
      if (r == null) { snack(context, 'Room closed'); Navigator.pop(context); return; }
      setState(() => room = r);
      final gm = r['game'] as Map?;
      if (gm != null && gm['status'] == 'finished' && !recorded) {
        recorded = true; recordResult(Game.fromJson(gm));
      }
    } catch (_) {}
  }
  bool get isHost => room?['hostId'] == me.id;
  List<Map<String,dynamic>> get ps =>
      (room?['players'] as List? ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
  Future<void> _start() async {
    final g = startGame(ps.map((p) => {'id': p['id'].toString(), 'name': p['name'].toString()}).toList());
    recorded = false;
    await Fs.setDoc('rooms/${widget.code}', {'status':'playing','game':g.toJson(),
        'updatedAt': DateTime.now().millisecondsSinceEpoch}, merge: true);
    _poll();
  }
  Future<void> _play(String card) async {
    final gm = room?['game'] as Map?;
    if (gm == null) return;
    try {
      final g = playCard(Game.fromJson(gm), me.id, card);
      setState(() => room = {...room!, 'game': g.toJson()});
      await Fs.setDoc('rooms/${widget.code}', {'game': g.toJson(),
          'status': g.status == 'finished' ? 'finished' : 'playing',
          'updatedAt': DateTime.now().millisecondsSinceEpoch}, merge: true);
    } catch (e) { snack(context, 'That card cannot be played now'); }
  }
  Future<void> _leave() async {
    final rest = ps.where((p) => p['id'] != me.id).toList();
    if (rest.isEmpty) { await Fs.deleteDoc('rooms/${widget.code}'); }
    else {
      await Fs.setDoc('rooms/${widget.code}', {'players': rest,
        if (isHost) 'hostId': rest.first['id'],
        if (isHost) 'hostName': rest.first['name'],
        'updatedAt': DateTime.now().millisecondsSinceEpoch}, merge: true);
    }
    if (mounted) Navigator.pop(context);
  }
  Future<void> _sendChat(String text) async {
    if (text.trim().isEmpty) return;
    final chat = (room?['chat'] as List? ?? []).toList();
    chat.add({'from': me.name, 'text': text.trim(), 'at': DateTime.now().millisecondsSinceEpoch});
    await Fs.setDoc('rooms/${widget.code}',
        {'chat': chat.length > 30 ? chat.sublist(chat.length - 30) : chat}, merge: true);
    chatC.clear(); _poll();
  }
  @override Widget build(BuildContext context) {
    final gm = room?['game'] as Map?;
    final chat = (room?['chat'] as List? ?? []);
    return Scaffold(
      appBar: AppBar(backgroundColor: kPurple, title: Text('Room ${widget.code}'),
        actions: [TextButton(onPressed: _leave,
            child: const Text('Leave', style: TextStyle(color: Colors.redAccent)))]),
      body: Container(decoration: bgDecor(), child: room == null
        ? const Center(child: CircularProgressIndicator(color: kGold))
        : ListView(children: [
          const SizedBox(height: 12),
          if (gm == null) ...[
            const Center(child: Text('Waiting for players…',
                style: TextStyle(color: Colors.white, fontSize: 18))),
            Center(child: Text('Share code: ${widget.code}',
                style: const TextStyle(color: kGold, fontSize: 22, fontWeight: FontWeight.w900))),
            for (final p in ps) ListTile(
              leading: goldAvatar(p['name'] ?? '?', p['photo'], size: 44),
              title: Text(p['name'] ?? '', style: const TextStyle(color: Colors.white)),
              subtitle: Text('@${p['username'] ?? ''}', style: const TextStyle(color: Colors.white54))),
            if (isHost) glossyBtn('Start Game', ps.length < 2 ? 'Need at least 2 players' : 'Deal the cards',
                kGreenBtn, Icons.play_arrow, ps.length < 2 ? () {} : _start),
          ] else ...[
            gameTable(Game.fromJson(gm), me.id, _play),
            if (gm['status'] == 'finished' && isHost)
              glossyBtn('Play Again', 'Same players, new deal', kGreenBtn, Icons.replay, _start),
          ],
          const Divider(color: Colors.white24),
          Wrap(alignment: WrapAlignment.center, children: [
            for (final e in ['😂','😭','😎','🔥','👏','😱','🤔','💪','🎉'])
              IconButton(icon: Text(e, style: const TextStyle(fontSize: 24)),
                  onPressed: () => _sendChat(e)),
          ]),
          for (final m in chat.reversed.take(8))
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Text('${(m as Map)['from']}: ${m['text']}',
                  style: const TextStyle(color: Colors.white70))),
          Padding(padding: const EdgeInsets.all(12), child: Row(children: [
            Expanded(child: TextField(controller: chatC,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(hintText: 'Type a message…',
                  hintStyle: TextStyle(color: Colors.white38)))),
            IconButton(icon: const Icon(Icons.send, color: kGold),
                onPressed: () => _sendChat(chatC.text)),
          ])),
        ])),
    );
  }
}

// ---------- Bots ----------
class BotGame extends StatefulWidget {
  final int count; final String level;
  const BotGame({super.key, required this.count, required this.level});
  @override State<BotGame> createState() => _BotState();
}
class _BotState extends State<BotGame> {
  late Game g; bool recorded = false;
  static const botNames = ['Bot Ali','Sheru','Raja','Munna','Goga','Billa','Chotu'];
  @override void initState() { super.initState(); _new(); }
  void _new() {
    recorded = false;
    g = startGame([
      {'id': me.id, 'name': me.name},
      for (var i = 0; i < widget.count; i++) {'id': 'bot$i', 'name': botNames[i]},
    ]);
    _maybeBot();
  }
  void _maybeBot() {
    if (g.status != 'playing') {
      if (!recorded) { recorded = true; recordResult(g); }
      return;
    }
    final turnId = g.players[g.turn].id;
    if (turnId == me.id) return;
    Future.delayed(const Duration(milliseconds: 800), () {
      if (!mounted || g.status != 'playing') return;
      final card = botChoose(g, turnId, widget.level);
      if (card.isNotEmpty) setState(() => playCard(g, turnId, card));
      _maybeBot();
    });
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: kPurple,
        title: Text('Play with Bots • ${widget.level[0].toUpperCase()}${widget.level.substring(1)}')),
    body: Container(decoration: bgDecor(), child: ListView(children: [
      const SizedBox(height: 12),
      gameTable(g, me.id, (card) {
        setState(() => playCard(g, me.id, card));
        _maybeBot();
      }),
      if (g.status == 'finished')
        glossyBtn('Play Again', 'New deal vs bots', kGreenBtn, Icons.replay,
            () => setState(_new)),
    ])),
  );
}
