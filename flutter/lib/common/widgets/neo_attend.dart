import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

// Pedidos de soporte activos, por id de RustDesk (los publica la consola al
// consultar el broker). Usa ValueNotifier (Flutter puro) para evitar las
// trampas de reactividad de GetX en un widget compartido.
final ValueNotifier<Map<String, Map<String, dynamic>>> neoPending =
    ValueNotifier<Map<String, Map<String, dynamic>>>({});

// Equipos guardados en esta PC, por id, para reconectar de un toque con la
// clave guardada.
final ValueNotifier<Set<String>> neoKnown = ValueNotifier<Set<String>>({});

// La consola registra acá cómo atender un pedido (sacarlo del broker y
// conectar) y cómo reconectar a un equipo guardado.
void Function(BuildContext, Map<String, dynamic>)? neoAttendHandler;
void Function(BuildContext, String)? neoConnectHandler;

// Botón que se muestra en la fila de un equipo de la lista nativa:
//  - "Atender" cuando ese equipo está pidiendo soporte ahora;
//  - "Conectar" cuando es un equipo guardado (clave guardada, un solo clic).
// Vacío en cualquier otro caso. Solo aplica a la consola (outgoing-only).
Widget neoAttendButton(BuildContext context, String id) {
  return ValueListenableBuilder<Map<String, Map<String, dynamic>>>(
    valueListenable: neoPending,
    builder: (context, pending, _) {
      return ValueListenableBuilder<Set<String>>(
        valueListenable: neoKnown,
        builder: (context, known, _) {
          bool outgoing = false;
          try {
            outgoing = bind.isOutgoingOnly();
          } catch (_) {}
          if (!outgoing) return const SizedBox.shrink();
          final item = pending[id];
          if (item != null) {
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
          }
          if (known.contains(id)) {
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => neoConnectHandler?.call(context, id),
                child: const Text('Conectar'),
              ),
            );
          }
          return const SizedBox.shrink();
        },
      );
    },
  );
}
