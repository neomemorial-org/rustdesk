import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

// Pedidos de soporte activos, por id de RustDesk (los publica la consola al
// consultar el broker). Usa ValueNotifier (Flutter puro) para evitar las
// trampas de reactividad de GetX en un widget compartido.
final ValueNotifier<Map<String, Map<String, dynamic>>> neoPending =
    ValueNotifier<Map<String, Map<String, dynamic>>>({});

// La consola registra acá cómo atender un pedido (sacar del broker + conectar).
void Function(BuildContext, Map<String, dynamic>)? neoAttendHandler;

// Botón "Atender" que se muestra en la fila de un equipo cuando ese equipo está
// pidiendo soporte. Vacío cuando no corresponde.
Widget neoAttendButton(BuildContext context, String id) {
  return ValueListenableBuilder<Map<String, Map<String, dynamic>>>(
    valueListenable: neoPending,
    builder: (context, pending, _) {
      Map<String, dynamic>? item;
      bool outgoing = false;
      try {
        item = pending[id];
        outgoing = bind.isOutgoingOnly();
      } catch (_) {}
      if (item == null || !outgoing) {
        return const SizedBox.shrink();
      }
      final data = item;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            visualDensity: VisualDensity.compact,
          ),
          onPressed: () => neoAttendHandler?.call(context, data),
          child: const Text('Atender'),
        ),
      );
    },
  );
}
