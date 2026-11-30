import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:window_manager/window_manager.dart';

const _kBroker = 'https://apps-soporte-broker.kc54fe.easypanel.host';
const _kTokenOption = 'neo-broker-token';
const _kDevicesOption = 'neo-devices';
const _kPermPassOption = 'neo-perm-pass';
const _kTimeout = Duration(seconds: 40);

class _BrokerError implements Exception {
  final int status;
  _BrokerError(this.status);
}

// Las llamadas van por el cliente HTTP de Rust: el de Dart cierra el programa
// en Windows 7.
Future<Map<String, dynamic>> _call(String method, String path,
    {Map<String, dynamic>? body, Map<String, String>? headers}) async {
  final url = '$_kBroker$path';
  await bind.mainHttpRequest(
      url: url,
      method: method.toLowerCase(),
      body: method == 'GET' ? null : jsonEncode(body ?? {}),
      header: jsonEncode({'Content-Type': 'application/json', ...?headers}));
  String? res = ' ';
  final deadline = DateTime.now().add(_kTimeout);
  while (res == ' ') {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException(url);
    await Future.delayed(const Duration(milliseconds: 100));
    res = await bind.mainGetHttpStatus(url: url);
  }
  // Ante un fallo de red Rust devuelve el texto del error, no JSON.
  final parsed = jsonDecode(res ?? '');
  final status = parsed['status_code'];
  if (status is! int) throw const FormatException('status_code');
  if (status < 200 || status >= 300) throw _BrokerError(status);
  final text = parsed['body'];
  if (text is! String || text.isEmpty) return {};
  final decoded = jsonDecode(text);
  return decoded is Map<String, dynamic> ? decoded : {};
}

String _errorText(Object e, {Map<int, String> byStatus = const {}}) {
  if (e is _BrokerError) {
    return byStatus[e.status] ??
        'El servicio de soporte respondió con un error (${e.status}).';
  }
  return 'No se pudo conectar con el servicio de soporte. Revisá la conexión a internet.';
}

/// Pedido de soporte de la ventana de solo entrante: se envía solo al abrir.
class NeoSolicitarSoporte extends StatefulWidget {
  const NeoSolicitarSoporte({Key? key}) : super(key: key);

  @override
  State<NeoSolicitarSoporte> createState() => _NeoSolicitarSoporteState();
}

class _NeoSolicitarSoporteState extends State<NeoSolicitarSoporte>
    with WindowListener {
  String? _rid;
  String? _cancel;
  String? _error;
  bool _busy = false;
  Timer? _renew;
  // Pedir soporte sin intervención; se apaga al cancelar o ante un error.
  bool _auto = true;
  Timer? _autoTimer;
  // null: nadie se conectó todavía; true: técnico conectado; false: ya terminó.
  bool? _attending;
  bool _visible = true;

  // Sin botón en la barra de tareas, minimizar equivale a mandarla a la bandeja.
  @override
  void onWindowMinimize() {
    windowManager.hide();
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setSkipTaskbar(true);
    _autoTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (bind.mainGetLocalOption(key: _kPermPassOption).isEmpty) {
        await _ensurePermanentPassword();
      }
      final visible = await windowManager.isVisible();
      if (!mounted) return;
      if (visible && !_visible) {
        // Reabierta desde la bandeja: Windows repone el botón de la barra de
        // tareas, y si no hay pedido ni técnico se vuelve a pedir soporte.
        windowManager.setSkipTaskbar(true);
        if (_rid == null && !_busy && _attending != true) {
          setState(() {
            _auto = true;
            _error = null;
          });
        }
      }
      _visible = visible;
      final connected = bind.mainNeoAliveConnCount() > 0;
      if (connected && _attending != true) {
        // El técnico entró: el broker ya sacó el pedido de la cola.
        _renew?.cancel();
        setState(() {
          _attending = true;
          _rid = null;
          _cancel = null;
          _auto = false;
          _error = null;
        });
      } else if (!connected && _attending == true) {
        setState(() => _attending = false);
      }
      if (_auto && _rid == null && !_busy && _ready) _send();
    });
  }

  bool get _ready =>
      int.tryParse(gFFI.serverModel.serverId.text.replaceAll(' ', '')) !=
          null &&
      bind.mainGetLocalOption(key: _kPermPassOption).isNotEmpty;

  // Contraseña fija propia de este equipo (distinta en cada PC). Queda guardada
  // y se informa al servicio, así el técnico reconecta sin volver a pedirla.
  Future<void> _ensurePermanentPassword() async {
    var pw = bind.mainGetLocalOption(key: _kPermPassOption);
    if (pw.isEmpty) {
      const chars = 'abcdefghijkmnpqrstuvwxyz23456789';
      final r = Random.secure();
      pw = List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
    }
    final ok = await bind.mainSetPermanentPasswordWithResult(password: pw);
    if (ok) {
      await bind.mainSetOption(
          key: 'verification-method', value: 'use-permanent-password');
      await bind.mainSetLocalOption(key: _kPermPassOption, value: pw);
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _renew?.cancel();
    _autoTimer?.cancel();
    super.dispose();
  }

  Future<void> _send() async {
    final key = bind.mainGetBuildinOption(key: 'neo-broker-client-key');
    if (key.isEmpty) {
      setState(() {
        _auto = false;
        _error = 'Falta configurar el servicio de soporte.';
      });
      return;
    }
    final id = gFFI.serverModel.serverId.text.replaceAll(' ', '');
    final pw = bind.mainGetLocalOption(key: _kPermPassOption);
    if (!_ready) {
      setState(() {
        _auto = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _call('POST', '/v1/solicitudes', headers: {
        'X-Client-Key': key
      }, body: {
        'id': id,
        'password': pw,
        'equipo': Platform.localHostname,
        'usuario': Platform.environment['USERNAME'] ?? '',
      });
      _rid = r['rid']?.toString();
      _cancel = r['cancel']?.toString();
      final vence = r['vence_s'];
      _renew?.cancel();
      if (vence is num && vence > 120) {
        _renew = Timer(Duration(seconds: vence.toInt() - 60), () {
          if (_rid != null) _send();
        });
      }
    } catch (e) {
      _rid = null;
      _auto = false;
      _error = _errorText(e, byStatus: {
        401: 'El servicio de soporte rechazó el pedido (clave de cliente inválida).',
        429: 'Demasiados pedidos seguidos. Esperá un minuto y probá de nuevo.',
      });
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _cancelRequest() async {
    final rid = _rid, cancel = _cancel;
    _renew?.cancel();
    setState(() {
      _rid = null;
      _cancel = null;
      _auto = false;
    });
    try {
      await _call('POST', '/v1/solicitudes/cancelar',
          body: {'rid': rid, 'cancel': cancel});
    } catch (_) {
      // El pedido vence solo en el servidor.
    }
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    Widget loading(String text) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Flexible(child: Text(text, style: small)),
          ],
        );
    final Widget content;
    if (_attending == true) {
      content = Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 18),
          const SizedBox(width: 8),
          Flexible(child: Text('Un técnico está conectado', style: small)),
        ],
      );
    } else if (_rid != null) {
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          loading('Soporte solicitado, esperando a un técnico…'),
          TextButton(onPressed: _cancelRequest, child: const Text('Cancelar')),
        ],
      );
    } else if (_auto || _busy) {
      content = Center(child: loading('Solicitando soporte…'));
    } else {
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: double.infinity,
            height: 38,
            child: ElevatedButton(
              onPressed: _send,
              child: Text(_error != null ? 'Reintentar' : 'Solicitar soporte'),
            ),
          ),
          if (_error == null && _attending == false)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('La sesión de soporte terminó.', style: small),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_error!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: small?.copyWith(color: Colors.red)),
            ),
        ],
      );
    }
    // Alto fijo: la ventana de solo entrante se dimensiona con el contenido.
    return Container(
      height: 110,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: content,
    );
  }
}

/// Panel "Pedidos de soporte" de la consola (solo saliente).
class NeoPedidosPanel extends StatefulWidget {
  const NeoPedidosPanel({Key? key}) : super(key: key);

  @override
  State<NeoPedidosPanel> createState() => _NeoPedidosPanelState();
}

class _NeoPedidosPanelState extends State<NeoPedidosPanel> {
  String _token = '';
  bool? _adminConfigured;
  List<Map<String, dynamic>> _items = [];
  // Equipos vistos alguna vez: id -> {password, equipo, usuario}. Guardado solo
  // en esta PC, para reconectar sin volver a pedir un pedido ni la contraseña.
  Map<String, Map<String, String>> _devices = {};
  String? _error;
  bool _busy = false;
  bool _polling = false;
  Timer? _timer;
  final _p0 = TextEditingController();
  final _p1 = TextEditingController();

  @override
  void initState() {
    super.initState();
    _token = bind.mainGetLocalOption(key: _kTokenOption);
    _loadDevices();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
    _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _p0.dispose();
    _p1.dispose();
    super.dispose();
  }

  Map<String, String> get _auth => {'Authorization': 'Bearer $_token'};

  Future<void> _setToken(String token) async {
    _token = token;
    await bind.mainSetLocalOption(key: _kTokenOption, value: token);
  }

  void _loadDevices() {
    try {
      final raw = bind.mainGetLocalOption(key: _kDevicesOption);
      if (raw.isNotEmpty) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _devices = m.map((k, v) =>
            MapEntry(k, Map<String, String>.from(v as Map)));
      }
    } catch (_) {}
  }

  Future<void> _saveDevices() async {
    await bind.mainSetLocalOption(
        key: _kDevicesOption, value: jsonEncode(_devices));
  }

  bool _remember(Map<String, dynamic> it) {
    final id = it['id']?.toString() ?? '';
    final pw = it['password']?.toString() ?? '';
    if (id.isEmpty || pw.isEmpty) return false;
    final prev = _devices[id];
    final next = {
      'password': pw,
      'equipo': it['equipo']?.toString() ?? '',
      'usuario': it['usuario']?.toString() ?? '',
    };
    if (prev != null &&
        prev['password'] == next['password'] &&
        prev['equipo'] == next['equipo'] &&
        prev['usuario'] == next['usuario']) {
      return false;
    }
    _devices[id] = next;
    return true;
  }

  void _reconnect(String id) {
    final pw = _devices[id]?['password'];
    if (pw == null || pw.isEmpty) return;
    connect(context, id, password: pw, isSharedPassword: false);
  }

  Future<void> _forgetDevice(String id) async {
    _devices.remove(id);
    await _saveDevices();
    if (mounted) setState(() {});
  }

  Future<void> _tick() async {
    if (_polling || _busy) return;
    _polling = true;
    try {
      if (_token.isEmpty) {
        if (_adminConfigured == null) {
          final r = await _call('GET', '/v1/estado');
          _adminConfigured = r['admin_configurado'] == true;
          _error = null;
        }
      } else {
        final r = await _call('GET', '/v1/admin/solicitudes', headers: _auth);
        final list = r['solicitudes'];
        _items = list is List
            ? list.whereType<Map<String, dynamic>>().toList()
            : [];
        var changed = false;
        for (final it in _items) {
          if (_remember(it)) changed = true;
        }
        if (changed) await _saveDevices();
        _error = null;
      }
    } catch (e) {
      if (e is _BrokerError && e.status == 401) {
        await _setToken('');
        _adminConfigured = null;
        _items = [];
        _error = 'La sesión venció. Ingresá la clave de nuevo.';
      } else {
        _error = _errorText(e);
      }
    }
    _polling = false;
    if (mounted) setState(() {});
  }

  Future<void> _submitPassword() async {
    final setup = _adminConfigured == false;
    final pw = _p0.text;
    if (setup && pw.length < 8) {
      setState(() => _error = 'La clave tiene que tener al menos 8 caracteres.');
      return;
    }
    if (setup && pw != _p1.text) {
      setState(() => _error = 'Las dos claves no coinciden.');
      return;
    }
    if (pw.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _call(
          'POST', setup ? '/v1/admin/setup' : '/v1/admin/login',
          body: {'password': pw});
      final token = r['token']?.toString() ?? '';
      if (token.isEmpty) throw _BrokerError(500);
      await _setToken(token);
      _p0.clear();
      _p1.clear();
    } catch (e) {
      if (e is _BrokerError && e.status == 409) _adminConfigured = true;
      _error = _errorText(e, byStatus: {
        401: 'Clave incorrecta.',
        409: 'La consola ya tiene una clave creada. Ingresala para entrar.',
        429: 'Demasiados intentos. Esperá un minuto y probá de nuevo.',
      });
    }
    _busy = false;
    if (mounted) setState(() {});
    _tick();
  }

  Future<void> _logout() async {
    final auth = _auth;
    await _setToken('');
    setState(() {
      _items = [];
      _adminConfigured = true;
      _error = null;
    });
    try {
      await _call('POST', '/v1/admin/logout', headers: auth);
    } catch (_) {
      // El token local ya se borró.
    }
  }

  Future<void> _attend(Map<String, dynamic> item) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _call(
          'POST', '/v1/admin/solicitudes/${item['rid']}/atender',
          headers: _auth);
      final id = r['id']?.toString() ?? '';
      final pw = r['password']?.toString() ?? '';
      if (id.isNotEmpty && pw.isNotEmpty) {
        _devices[id] = {
          'password': pw,
          'equipo': item['equipo']?.toString() ?? '',
          'usuario': item['usuario']?.toString() ?? '',
        };
        await _saveDevices();
      }
      if (mounted && id.isNotEmpty) {
        connect(context, id, password: pw, isSharedPassword: false);
      }
    } catch (e) {
      _error = _errorText(e, byStatus: {
        404: 'Ese pedido ya fue atendido o venció.',
      });
    }
    _busy = false;
    if (mounted) setState(() {});
    _tick();
  }

  String _wait(dynamic s) {
    final n = s is num ? s.toInt() : 0;
    return n < 60 ? 'hace ${n}s' : 'hace ${n ~/ 60} min';
  }

  Widget _passwordForm(BuildContext context) {
    final setup = _adminConfigured == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(setup
            ? 'Crear clave de la consola (mínimo 8 caracteres)'
            : 'Ingresá la clave de la consola'),
        const SizedBox(height: 8),
        Row(children: [
          SizedBox(
            width: 200,
            child: TextField(
              controller: _p0,
              obscureText: true,
              decoration:
                  const InputDecoration(isDense: true, hintText: 'Clave'),
              onSubmitted: (_) => setup ? null : _submitPassword(),
            ),
          ),
          if (setup) const SizedBox(width: 8),
          if (setup)
            SizedBox(
              width: 200,
              child: TextField(
                controller: _p1,
                obscureText: true,
                decoration: const InputDecoration(
                    isDense: true, hintText: 'Repetir clave'),
                onSubmitted: (_) => _submitPassword(),
              ),
            ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: _busy ? null : _submitPassword,
            child: Text(setup ? 'Crear clave' : 'Entrar'),
          ),
        ]),
      ],
    );
  }

  Widget _devicesList(BuildContext context) {
    final pendingById = <String, Map<String, dynamic>>{
      for (final it in _items)
        if ((it['id']?.toString() ?? '').isNotEmpty)
          it['id'].toString(): it,
    };
    // Un solo listado: los que solicitan soporte van primero, con "Atender" en
    // su propia fila; el resto de los equipos guardados muestran "Conectar".
    final ids = <String>[
      ...pendingById.keys,
      ..._devices.keys.where((id) => !pendingById.containsKey(id)),
    ];
    if (ids.isEmpty) {
      return Text('No hay equipos todavía',
          style: Theme.of(context).textTheme.bodySmall);
    }
    final accent = Theme.of(context).colorScheme.primary;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ListView(
        shrinkWrap: true,
        children: ids.map((id) {
          final pending = pendingById[id];
          final d = _devices[id] ??
              {
                'equipo': pending?['equipo']?.toString() ?? '',
                'usuario': pending?['usuario']?.toString() ?? '',
              };
          final requesting = pending != null;
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              color: requesting ? accent.withOpacity(0.12) : null,
              border:
                  requesting ? Border.all(color: accent.withOpacity(0.5)) : null,
            ),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatID(id)}  ·  ${d['equipo'] ?? ''}  ·  ${d['usuario'] ?? ''}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: requesting
                              ? FontWeight.w600
                              : FontWeight.normal),
                    ),
                    if (requesting)
                      Text('Solicita soporte · ${_wait(pending['espera_s'])}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: accent)),
                  ],
                ),
              ),
              if (requesting)
                ElevatedButton(
                  onPressed: _busy ? null : () => _attend(pending),
                  child: const Text('Atender'),
                )
              else
                ElevatedButton(
                  onPressed: _busy ? null : () => _reconnect(id),
                  child: const Text('Conectar'),
                ),
              IconButton(
                tooltip: 'Quitar',
                icon: const Icon(Icons.close, size: 16),
                onPressed:
                    _busy || requesting ? null : () => _forgetDevice(id),
              ),
            ]),
          );
        }).toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = _token.isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text('Equipos de soporte',
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            if (loggedIn)
              TextButton(
                  onPressed: _logout, child: const Text('Cerrar sesión')),
          ]),
          const SizedBox(height: 8),
          if (loggedIn)
            _devicesList(context)
          else if (_adminConfigured != null)
            _passwordForm(context)
          else if (_error == null)
            Text('Conectando…', style: Theme.of(context).textTheme.bodySmall),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          const Divider(),
        ],
      ),
    );
  }
}
