import 'dart:async';
import 'dart:io';
import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'pages/home_page.dart';
import 'pages/clients_page.dart';
import 'pages/stats_page.dart';
import 'pages/settings_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.instance.init();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lagar dos Pardieiros',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
        useMaterial3: true,
      ),
      home: const RootShell(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});
  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int index = 0;

  final pages = const [
    HomePage(),
    ClientsPage(),
    StatsPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lagar dos Pardieiros'),
      ),
      body: pages[index],
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.add_circle_outline), label: 'Entrega'),
          NavigationDestination(icon: Icon(Icons.people_alt_outlined), label: 'Clientes'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'Estatísticas'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Definições'),
        ],
        onDestinationSelected: (i) => setState(() => index = i),
      ),
    );
  }
}

// -------------------- DATA & DB --------------------
class Client {
  final int? id;
  final String name;
  final String phone;
  final String nif;
  Client({this.id, required this.name, required this.phone, required this.nif});

  Map<String, Object?> toMap() => {'id': id, 'name': name, 'phone': phone, 'nif': nif};
  static Client fromMap(Map<String, Object?> m) => Client(
    id: m['id'] as int?,
    name: m['name'] as String,
    phone: m['phone'] as String,
    nif: m['nif'] as String,
  );
}

class Delivery {
  final int? id;
  final int clientId;
  final double kg;
  final DateTime date;
  Delivery({this.id, required this.clientId, required this.kg, required this.date});

  Map<String, Object?> toMap() => {
    'id': id,
    'client_id': clientId,
    'kg': kg,
    'date': date.toIso8601String(),
  };
  static Delivery fromMap(Map<String, Object?> m) => Delivery(
    id: m['id'] as int?,
    clientId: m['client_id'] as int,
    kg: (m['kg'] as num).toDouble(),
    date: DateTime.parse(m['date'] as String),
  );
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();
  Database? _db;
  double _percentCache = 0.10; // default 10%

  Future<void> init() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'lagar_dos_pardieiros.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE clients(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            phone TEXT NOT NULL,
            nif TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE deliveries(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            client_id INTEGER NOT NULL,
            kg REAL NOT NULL,
            date TEXT NOT NULL,
            FOREIGN KEY(client_id) REFERENCES clients(id) ON DELETE CASCADE
          );
        ''');
        await db.execute('''
          CREATE TABLE app_settings(
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          );
        ''');
        await db.insert('app_settings', {'key': 'percent', 'value': '0.10'});
      },
    );
    _percentCache = await getPercent();
  }

  Database get db => _db!;

  // Settings
  Future<double> getPercent() async {
    final rows = await db.query('app_settings', where: 'key=?', whereArgs: ['percent'], limit: 1);
    if (rows.isEmpty) return 0.10;
    return double.tryParse(rows.first['value'] as String) ?? 0.10;
    }

  Future<void> setPercent(double p) async {
    _percentCache = p;
    await db.insert('app_settings', {'key': 'percent', 'value': p.toStringAsFixed(4)},
      conflictAlgorithm: ConflictAlgorithm.replace);
  }

  double litersFromKg(double kg) => kg * _percentCache;

  // Clients
  Future<int> addClient(Client c) async => await db.insert('clients', c.toMap());
  Future<List<Client>> allClients() async {
    final rows = await db.query('clients', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map((e) => Client.fromMap(e)).toList();
  }
  Future<Client?> getClient(int id) async {
    final rows = await db.query('clients', where: 'id=?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Client.fromMap(rows.first);
  }

  // Deliveries
  Future<int> addDelivery(Delivery d) async => await db.insert('deliveries', d.toMap());
  Future<List<Delivery>> deliveriesForClient(int clientId) async {
    final rows = await db.query('deliveries', where: 'client_id=?', whereArgs: [clientId], orderBy: 'date DESC');
    return rows.map((e) => Delivery.fromMap(e)).toList();
  }
  Future<double> totalKgForClient(int clientId) async {
    final r = await db.rawQuery('SELECT SUM(kg) AS t FROM deliveries WHERE client_id=?', [clientId]);
    final v = r.first['t'] as num?;
    return (v ?? 0).toDouble();
  }
  Future<List<Map<String, Object?>>> totalsAllClients() async {
    final r = await db.rawQuery('''
      SELECT c.id, c.name, c.phone, c.nif, COALESCE(SUM(d.kg),0) as totalKg
      FROM clients c
      LEFT JOIN deliveries d ON d.client_id=c.id
      GROUP BY c.id, c.name, c.phone, c.nif
      ORDER BY c.name COLLATE NOCASE ASC
    ''');
    return r;
  }

  Future<File> exportCsv() async {
    final rows = await db.rawQuery('''
      SELECT c.name, c.phone, c.nif, d.kg, d.date
      FROM deliveries d
      JOIN clients c ON c.id=d.client_id
      ORDER BY d.date DESC
    ''');
    final list = <List<dynamic>>[];
    list.add(['Client','Phone','NIF','KG','Date']);
    for (final m in rows) {
      list.add([m['name'], m['phone'], m['nif'], m['kg'], m['date']]);
    }
    final csv = const ListToCsvConverter().convert(list);
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'lagar_export_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv'));
    await file.writeAsString(csv);
    return file;
  }

  // Stats: monthly totals
  Future<List<Map<String, Object?>>> monthlyTotals({int months=12}) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month - (months-1), 1);
    final rows = await db.rawQuery('''
      SELECT strftime('%Y-%m', date) as ym, SUM(kg) as totalKg
      FROM deliveries
      WHERE date >= ?
      GROUP BY ym
      ORDER BY ym
    ''', [start.toIso8601String()]);
    return rows;
  }
}
