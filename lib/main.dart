import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Carnet de Depenses',
    home: Step1MysqlConfigScreen(),
  ));
}

// ============================================================
// CONFIGURATION SERVEUR MYSQL & SESSION UTILISATEUR
// ============================================================
class MysqlServerConfig {
  String host;
  String port;
  String database;
  String username;
  String password;
  String apiUrl;

  MysqlServerConfig({
    required this.host,
    this.port = '3306',
    required this.database,
    required this.username,
    this.password = '',
    required this.apiUrl,
  });

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'db': database,
        'user': username,
        'pass': password,
      };

  static Future<MysqlServerConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return MysqlServerConfig(
      host: prefs.getString('mysql_host') ?? '192.168.1.10',
      port: prefs.getString('mysql_port') ?? '3306',
      database: prefs.getString('mysql_db') ?? 'carnet_depenses',
      username: prefs.getString('mysql_user') ?? 'root',
      password: prefs.getString('mysql_pass') ?? '',
      apiUrl: prefs.getString('mysql_api_url') ??
          'http://192.168.1.10/carnet_api/api_carnet.php',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('mysql_host', host);
    await prefs.setString('mysql_port', port);
    await prefs.setString('mysql_db', database);
    await prefs.setString('mysql_user', username);
    await prefs.setString('mysql_pass', password);
    await prefs.setString('mysql_api_url', apiUrl);
  }
}

class CurrentSession {
  final int id;
  final String login;
  final String nomComplet;
  final String role;

  CurrentSession({
    required this.id,
    required this.login,
    required this.nomComplet,
    required this.role,
  });

  bool get isAdmin => role.toLowerCase() == 'admin';
}

// ============================================================
// SERVICE SQLITE LOCAL (SECOURS / MODE HORS LIGNE)
// ============================================================
class LocalSqliteBackup {
  static Database? _db;

  static Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'carnet_depenses_local.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personne (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            nom TEXT NOT NULL,
            telephone TEXT,
            notes TEXT,
            date_creation INTEGER NOT NULL DEFAULT 0,
            isDeleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS accounts (
            _id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS utilisateur (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            login TEXT NOT NULL UNIQUE,
            nom_complet TEXT,
            role TEXT NOT NULL,
            actif INTEGER NOT NULL DEFAULT 1
          )
        ''');
        await db.insert('utilisateur', {
          'login': 'Admin',
          'nom_complet': 'Administrateur Principal',
          'role': 'admin',
          'actif': 1,
        });
      },
    );
    return _db!;
  }
}

// ============================================================
// CLIENT API MYSQL (VIA SCRIPT PHP SUR L'ORDINATEUR)
// ============================================================
class MysqlApiClient {
  final MysqlServerConfig config;

  MysqlApiClient(this.config);

  Future<Map<String, dynamic>> callAction(
    String action, {
    Map<String, dynamic>? payload,
  }) async {
    final uri = Uri.parse(config.apiUrl).replace(queryParameters: {
      'action': action,
      'host': config.host,
      'port': config.port,
      'db': config.database,
      'user': config.username,
      'pass': config.password,
    });

    final response = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            ...config.toJson(),
            'action': action,
            ...?payload,
          }),
        )
        .timeout(const Duration(seconds: 12));

    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) {
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          decoded['ok'] == true) {
        return decoded;
      }
      throw Exception(decoded['error'] ?? 'Erreur serveur (${response.statusCode})');
    }
    throw Exception('Reponse invalide du serveur');
  }
}

// ============================================================
// ETAPE 1 : INTERFACE CONNEXION SERVEUR MYSQL (PC)
// ============================================================
class Step1MysqlConfigScreen extends StatefulWidget {
  const Step1MysqlConfigScreen({super.key});

  @override
  State<Step1MysqlConfigScreen> createState() => _Step1MysqlConfigScreenState();
}

class _Step1MysqlConfigScreenState extends State<Step1MysqlConfigScreen> {
  final _serverCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _dbCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _apiUrlCtrl = TextEditingController();

  bool _loading = false;
  bool _obscurePass = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSavedConfig();
  }

  Future<void> _loadSavedConfig() async {
    final cfg = await MysqlServerConfig.load();
    setState(() {
      _serverCtrl.text = cfg.host;
      _portCtrl.text = cfg.port;
      _dbCtrl.text = cfg.database;
      _userCtrl.text = cfg.username;
      _passCtrl.text = cfg.password;
      _apiUrlCtrl.text = cfg.apiUrl;
    });
  }

  MysqlServerConfig _buildConfig() {
    final host = _serverCtrl.text.trim();
    final port = _portCtrl.text.trim().isEmpty ? '3306' : _portCtrl.text.trim();
    final db = _dbCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    final apiUrl = _apiUrlCtrl.text.trim().isNotEmpty
        ? _apiUrlCtrl.text.trim()
        : 'http://$host/carnet_api/api_carnet.php';

    return MysqlServerConfig(
      host: host,
      port: port,
      database: db,
      username: user,
      password: pass,
      apiUrl: apiUrl,
    );
  }

  Future<void> _connecterServeur() async {
    final cfg = _buildConfig();
    if (cfg.host.isEmpty || cfg.database.isEmpty || cfg.username.isEmpty) {
      setState(() {
        _error = 'Veuillez renseigner l'adresse du serveur, la base et l'utilisateur.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      await cfg.save();
      final client = MysqlApiClient(cfg);
      await client.callAction('ping');

      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Step2AdminLoginScreen(config: cfg),
        ),
      );
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Etape 1 — Serveur MySQL PC'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: Colors.blue.shade50,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Configurez la connexion vers votre serveur MySQL sur ordinateur (via WampServer / PHP). '
                  'Si la base n'existe pas encore, elle sera creee automatiquement.',
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _serverCtrl,
              decoration: const InputDecoration(
                labelText: 'Adresse du serveur (ex: 192.168.1.10)',
                prefixIcon: Icon(Icons.dns),
                border: OutlineInputBorder(),
              ),
              onChanged: (val) {
                final cleanHost = val.trim();
                if (cleanHost.isNotEmpty) {
                  _apiUrlCtrl.text =
                      'http://$cleanHost/carnet_api/api_carnet.php';
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _dbCtrl,
              decoration: const InputDecoration(
                labelText: 'Nom de la base de donnees',
                prefixIcon: Icon(Icons.storage),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _userCtrl,
              decoration: const InputDecoration(
                labelText: 'Utilisateur MySQL (ex: root)',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passCtrl,
              obscureText: _obscurePass,
              decoration: InputDecoration(
                labelText: 'Mot de passe MySQL (laisser vide si aucun)',
                prefixIcon: const Icon(Icons.lock),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                      _obscurePass ? Icons.visibility : Icons.visibility_off),
                  onPressed: () =>
                      setState(() => _obscurePass = !_obscurePass),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _portCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Port MySQL (defaut: 3306)',
                prefixIcon: Icon(Icons.settings_ethernet),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _apiUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL script PHP sur le PC',
                prefixIcon: Icon(Icons.link),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(
                      color: Colors.red, fontWeight: FontWeight.w600),
                ),
              ),
            ElevatedButton.icon(
              onPressed: _loading ? null : _connecterServeur,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link),
              label: Text(
                _loading ? 'Connexion en cours...' : 'Connecter au serveur',
              ),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// ETAPE 2 : CONNEXION ADMINISTRATEUR PAR DEFAUT (Admin / Admin)
// ============================================================
class Step2AdminLoginScreen extends StatefulWidget {
  final MysqlServerConfig config;

  const Step2AdminLoginScreen({super.key, required this.config});

  @override
  State<Step2AdminLoginScreen> createState() => _Step2AdminLoginScreenState();
}

class _Step2AdminLoginScreenState extends State<Step2AdminLoginScreen> {
  final _loginCtrl = TextEditingController(text: 'Admin');
  final _passCtrl = TextEditingController(text: 'Admin');
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  Future<void> _seConnecter() async {
    final login = _loginCtrl.text.trim();
    final pass = _passCtrl.text;

    if (login.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Saisissez l'utilisateur et le mot de passe.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final client = MysqlApiClient(widget.config);
      final res = await client.callAction('login', payload: {
        'login': login,
        'password': pass,
      });

      final u = res['user'] as Map<String, dynamic>;
      final session = CurrentSession(
        id: int.tryParse(u['id'].toString()) ?? 1,
        login: u['login'].toString(),
        nomComplet: (u['nom_complet'] ?? u['login']).toString(),
        role: (u['role'] ?? 'utilisateur').toString(),
      );

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => MainWorkspaceScreen(
            config: widget.config,
            session: session,
          ),
        ),
      );
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Etape 2 — Connexion Admin'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: Colors.green.shade50,
              child: ListTile(
                leading: const Icon(Icons.check_circle, color: Colors.green),
                title: Text('Serveur connecte : ${widget.config.host}'),
                subtitle: Text('Base : ${widget.config.database}'),
              ),
            ),
            const SizedBox(height: 12),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Compte administrateur par defaut :
'
                  'Utilisateur : Admin   |   Mot de passe : Admin   |   Role : admin',
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _loginCtrl,
              decoration: const InputDecoration(
                labelText: 'Utilisateur',
                prefixIcon: Icon(Icons.admin_panel_settings),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passCtrl,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: 'Mot de passe',
                prefixIcon: const Icon(Icons.password),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon:
                      Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(
                      color: Colors.red, fontWeight: FontWeight.w600),
                ),
              ),
            ElevatedButton.icon(
              onPressed: _loading ? null : _seConnecter,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login),
              label: Text(_loading ? 'Verification...' : 'Se connecter'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// ESPACE PRINCIPAL : GESTION DES TABLES + ADMINISTRATION
// ============================================================
class MainWorkspaceScreen extends StatefulWidget {
  final MysqlServerConfig config;
  final CurrentSession session;

  const MainWorkspaceScreen({
    super.key,
    required this.config,
    required this.session,
  });

  @override
  State<MainWorkspaceScreen> createState() => _MainWorkspaceScreenState();
}

class _MainWorkspaceScreenState extends State<MainWorkspaceScreen> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      TablesManagerTab(client: MysqlApiClient(widget.config)),
      AdminPanelTab(
        client: MysqlApiClient(widget.config),
        session: widget.session,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text('Carnet (${widget.session.login} • ${widget.session.role})'),
        actions: [
          IconButton(
            tooltip: 'Changer de serveur',
            icon: const Icon(Icons.settings),
            onPressed: () {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const Step1MysqlConfigScreen()),
                (route) => false,
              );
            },
          ),
        ],
      ),
      body: pages[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: (idx) => setState(() => _selectedIndex = idx),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.table_chart),
            label: 'Tables',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.admin_panel_settings),
            label: 'Administration',
          ),
        ],
      ),
    );
  }
}

// ============================================================
// ONGLET 1 : GESTION DES TABLES MYSQL (personne, dette,
// paiement_dette, cashTransaction, accounts, notebook)
// ============================================================
class TablesManagerTab extends StatefulWidget {
  final MysqlApiClient client;

  const TablesManagerTab({super.key, required this.client});

  @override
  State<TablesManagerTab> createState() => _TablesManagerTabState();
}

class _TablesManagerTabState extends State<TablesManagerTab> {
  String _selectedTable = 'personne';
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _personnes = [];
  List<Map<String, dynamic>> _dettes = [];

  bool _loading = false;
  String? _error;

  final _field1Ctrl = TextEditingController();
  final _field2Ctrl = TextEditingController();
  final _field3Ctrl = TextEditingController();
  String _typeArticle = 'autre';
  int? _selectedPersonneId;
  int? _selectedDetteId;

  final Map<String, String> _tableLabels = const {
    'personne': 'Personnes (personne)',
    'dette': 'Dettes (dette)',
    'paiement_dette': 'Paiements (paiement_dette)',
    'cashTransaction': 'Caisse (cashTransaction)',
    'accounts': 'Comptes (accounts)',
    'notebook': 'Carnet notes (notebook)',
  };

  @override
  void initState() {
    super.initState();
    _loadTable();
  }

  Future<void> _loadTable() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      String action;
      switch (_selectedTable) {
        case 'dette':
          action = 'list_dettes';
          break;
        case 'paiement_dette':
          action = 'list_paiements';
          break;
        case 'cashTransaction':
          action = 'list_transactions';
          break;
        case 'accounts':
          action = 'list_accounts';
          break;
        case 'notebook':
          action = 'list_notebook';
          break;
        default:
          action = 'list_personnes';
      }

      final res = await widget.client.callAction(action);
      final list = (res['data'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      if (_selectedTable == 'personne') {
        _personnes = list;
        if (_personnes.isNotEmpty && _selectedPersonneId == null) {
          _selectedPersonneId = int.tryParse(_personnes.first['id'].toString());
        }
      }
      if (_selectedTable == 'dette') {
        _dettes = list;
        if (_dettes.isNotEmpty && _selectedDetteId == null) {
          _selectedDetteId = int.tryParse(_dettes.first['id'].toString());
        }
      }

      setState(() => _rows = list);
    } catch (e) {
      setState(() {
        _rows = [];
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addRecord() async {
    setState(() => _error = null);
    try {
      switch (_selectedTable) {
        case 'personne':
          if (_field1Ctrl.text.trim().isEmpty) return;
          await widget.client.callAction('add_personne', payload: {
            'nom': _field1Ctrl.text.trim(),
            'telephone': _field2Ctrl.text.trim(),
            'notes': _field3Ctrl.text.trim(),
          });
          break;
        case 'dette':
          if (_field1Ctrl.text.trim().isEmpty) return;
          final prix = double.tryParse(_field2Ctrl.text.trim().replaceAll(',', '.')) ?? 0.0;
          await widget.client.callAction('add_dette', payload: {
            'personne_id': _selectedPersonneId ?? 0,
            'type_article': _typeArticle,
            'designation': _field1Ctrl.text.trim(),
            'prix': prix,
            'date_dette': DateTime.now().millisecondsSinceEpoch,
            'notes': _field3Ctrl.text.trim(),
          });
          break;
        case 'paiement_dette':
          final montant = double.tryParse(_field1Ctrl.text.trim().replaceAll(',', '.')) ?? 0.0;
          if (montant <= 0) return;
          await widget.client.callAction('add_paiement', payload: {
            'dette_id': _selectedDetteId ?? 0,
            'date_paiement': DateTime.now().millisecondsSinceEpoch,
            'montant': montant,
            'notes': _field2Ctrl.text.trim(),
          });
          break;
        case 'cashTransaction':
          final montant = double.tryParse(_field1Ctrl.text.trim().replaceAll(',', '.')) ?? 0.0;
          await widget.client.callAction('add_transaction', payload: {
            'cash_in': montant >= 0 ? montant : 0.0,
            'cash_out': montant < 0 ? montant.abs() : 0.0,
            'description': _field2Ctrl.text.trim(),
            'accounts': _field3Ctrl.text.trim().isEmpty ? 'Principal' : _field3Ctrl.text.trim(),
          });
          break;
        case 'accounts':
          if (_field1Ctrl.text.trim().isEmpty) return;
          await widget.client.callAction('add_account', payload: {
            'name': _field1Ctrl.text.trim(),
          });
          break;
        case 'notebook':
          if (_field1Ctrl.text.trim().isEmpty) return;
          await widget.client.callAction('add_notebook', payload: {
            'note': _field1Ctrl.text.trim(),
            'completed': '0',
          });
          break;
      }

      _field1Ctrl.clear();
      _field2Ctrl.clear();
      _field3Ctrl.clear();
      await _loadTable();
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Widget _buildFormForTable() {
    switch (_selectedTable) {
      case 'dette':
        return Column(
          children: [
            if (_personnes.isNotEmpty)
              DropdownButtonFormField<int>(
                value: _selectedPersonneId,
                decoration: const InputDecoration(
                  labelText: 'Personne',
                  border: OutlineInputBorder(),
                ),
                items: _personnes.map((pItem) {
                  final id = int.tryParse(pItem['id'].toString()) ?? 0;
                  return DropdownMenuItem<int>(
                    value: id,
                    child: Text('${pItem['nom']} (#$id)'),
                  );
                }).toList(),
                onChanged: (v) => setState(() => _selectedPersonneId = v),
              ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _typeArticle,
              decoration: const InputDecoration(
                labelText: 'Type d'article',
                border: OutlineInputBorder(),
              ),
              items: const ['film', 'serie', 'musique', 'autre']
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) => setState(() => _typeArticle = v ?? 'autre'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field1Ctrl,
              decoration: const InputDecoration(
                labelText: 'Designation',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field2Ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Prix',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        );
      case 'paiement_dette':
        return Column(
          children: [
            if (_dettes.isNotEmpty)
              DropdownButtonFormField<int>(
                value: _selectedDetteId,
                decoration: const InputDecoration(
                  labelText: 'Dette concernee',
                  border: OutlineInputBorder(),
                ),
                items: _dettes.map((dItem) {
                  final id = int.tryParse(dItem['id'].toString()) ?? 0;
                  return DropdownMenuItem<int>(
                    value: id,
                    child: Text('${dItem['designation']} (Reste: ${dItem['reste_a_payer']})'),
                  );
                }).toList(),
                onChanged: (v) => setState(() => _selectedDetteId = v),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _field1Ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Montant paye',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field2Ctrl,
              decoration: const InputDecoration(
                labelText: 'Notes',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        );
      case 'cashTransaction':
        return Column(
          children: [
            TextField(
              controller: _field1Ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Montant (+ entree, - sortie)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field2Ctrl,
              decoration: const InputDecoration(
                labelText: 'Description',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field3Ctrl,
              decoration: const InputDecoration(
                labelText: 'Compte (ex: Principal)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        );
      case 'accounts':
        return TextField(
          controller: _field1Ctrl,
          decoration: const InputDecoration(
            labelText: 'Nom du compte',
            border: OutlineInputBorder(),
          ),
        );
      case 'notebook':
        return TextField(
          controller: _field1Ctrl,
          decoration: const InputDecoration(
            labelText: 'Note',
            border: OutlineInputBorder(),
          ),
        );
      default:
        return Column(
          children: [
            TextField(
              controller: _field1Ctrl,
              decoration: const InputDecoration(
                labelText: 'Nom complet',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field2Ctrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Telephone',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _field3Ctrl,
              decoration: const InputDecoration(
                labelText: 'Notes',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        );
    }
  }

  String _formatRowTitle(Map<String, dynamic> r) {
    switch (_selectedTable) {
      case 'personne':
        return '${r['nom']} (${r['telephone'] ?? 'sans tel'})';
      case 'dette':
        return '${r['designation']} • ${r['prix']} [${r['statut'] ?? ''}]';
      case 'paiement_dette':
        return 'Paiement : ${r['montant']} (${r['dette_designation'] ?? 'Dette #${r['dette_id']}'})';
      case 'cashTransaction':
        return 'Entree: ${r['cash_in']} | Sortie: ${r['cash_out']} (${r['description'] ?? ''})';
      case 'accounts':
        return '${r['name']}';
      case 'notebook':
        return '${r['note']}';
      default:
        return r.toString();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          DropdownButtonFormField<String>(
            value: _selectedTable,
            decoration: const InputDecoration(
              labelText: 'Choisir une table',
              border: OutlineInputBorder(),
            ),
            items: _tableLabels.entries
                .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                .toList(),
            onChanged: (val) {
              if (val == null) return;
              setState(() {
                _selectedTable = val;
                _field1Ctrl.clear();
                _field2Ctrl.clear();
                _field3Ctrl.clear();
              });
              _loadTable();
            },
          ),
          const SizedBox(height: 10),
          _buildFormForTable(),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _addRecord,
              icon: const Icon(Icons.add),
              label: const Text('Ajouter dans MySQL'),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const Divider(height: 16),
          if (_loading)
            const CircularProgressIndicator()
          else
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadTable,
                child: ListView.builder(
                  itemCount: _rows.length,
                  itemBuilder: (context, idx) {
                    final row = _rows[idx];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(child: Text('${idx + 1}')),
                        title: Text(_formatRowTitle(row)),
                        subtitle: Text('ID: ${row['id'] ?? row['_id'] ?? ''}'),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================
// ONGLET 2 : ADMINISTRATION (UTILISATEURS & ROLES)
// ============================================================
class AdminPanelTab extends StatefulWidget {
  final MysqlApiClient client;
  final CurrentSession session;

  const AdminPanelTab({
    super.key,
    required this.client,
    required this.session,
  });

  @override
  State<AdminPanelTab> createState() => _AdminPanelTabState();
}

class _AdminPanelTabState extends State<AdminPanelTab> {
  final _loginCtrl = TextEditingController();
  final _nomCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String _role = 'utilisateur';

  List<Map<String, dynamic>> _users = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.client.callAction('list_users');
      final list = (res['data'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      setState(() => _users = list);
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createUser() async {
    if (!widget.session.isAdmin) {
      setState(() => _error = 'Seul un administrateur peut creer des comptes.');
      return;
    }
    final login = _loginCtrl.text.trim();
    if (login.isEmpty) return;

    setState(() => _error = null);
    try {
      await widget.client.callAction('create_user', payload: {
        'login': login,
        'nom_complet': _nomCtrl.text.trim().isEmpty ? login : _nomCtrl.text.trim(),
        'password': _passCtrl.text.isEmpty ? '1234' : _passCtrl.text,
        'role': _role,
      });
      _loginCtrl.clear();
      _nomCtrl.clear();
      _passCtrl.clear();
      await _loadUsers();
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _toggleActive(Map<String, dynamic> u) async {
    if (!widget.session.isAdmin) return;
    final id = int.tryParse(u['id'].toString()) ?? 0;
    final currentActif = int.tryParse(u['actif'].toString()) ?? 1;
    final nextActif = currentActif == 1 ? 0 : 1;

    try {
      await widget.client.callAction('toggle_user', payload: {
        'id': id,
        'actif': nextActif,
      });
      await _loadUsers();
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            color: Colors.amber.shade50,
            child: ListTile(
              leading: const Icon(Icons.security),
              title: Text('Session active : ${widget.session.login}'),
              subtitle: Text(
                'Role : ${widget.session.role} • '
                '${widget.session.isAdmin ? 'Droits complets d'administration' : 'Acces limite'}',
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (widget.session.isAdmin) ...[
            const Text(
              'Ajouter un utilisateur',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _loginCtrl,
              decoration: const InputDecoration(
                labelText: 'Identifiant (login)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nomCtrl,
              decoration: const InputDecoration(
                labelText: 'Nom complet',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _passCtrl,
              obscureText: _obscurePassPlaceholder(),
              decoration: const InputDecoration(
                labelText: 'Mot de passe (defaut: 1234)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _role,
              decoration: const InputDecoration(
                labelText: 'Role',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'utilisateur', child: Text('utilisateur')),
                DropdownMenuItem(value: 'admin', child: Text('admin')),
              ],
              onChanged: (v) => setState(() => _role = v ?? 'utilisateur'),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _createUser,
              icon: const Icon(Icons.person_add),
              label: const Text('Creer l'utilisateur'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const Divider(height: 20),
          const Text(
            'Comptes existants dans la table utilisateur',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else
            ..._users.map((u) {
              final actif = (int.tryParse(u['actif'].toString()) ?? 1) == 1;
              return Card(
                child: ListTile(
                  leading: Icon(
                    u['role'] == 'admin' ? Icons.verified_user : Icons.person,
                  ),
                  title: Text('${u['login']} (${u['role']})'),
                  subtitle: Text('${u['nom_complet'] ?? ''} • ${actif ? 'Actif' : 'Inactif'}'),
                  trailing: widget.session.isAdmin
                      ? Switch(
                          value: actif,
                          onChanged: (_) => _toggleActive(u),
                        )
                      : null,
                ),
              );
            }),
        ],
      ),
    );
  }

  bool _obscurePassPlaceholder() => true;
}
