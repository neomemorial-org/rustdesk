import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter_hbb/models/platform_model.dart';

// Pedidos de soporte activos, por id de RustDesk (los publica la consola al
// consultar el broker). Queda vacío en web / variantes no-consola.
final RxMap<String, Map<String, dynamic>> neoPending =
    <String, Map<String, dynamic>>{}.obs;

// La consola registra acá cómo atender un pedido (sacar del broker + conectar).
void Function(BuildContext, Map<String, dynamic>)? neoAttendHandler;

// Botón "Atender" que se muestra en la fila de un equipo cuando ese equipo está
// pidiendo soporte. Vacío cuando no corresponde.
Widget neoAttendButton(BuildContext context, String id) {
  return Obx(() {
    final item = neoPending[id];
    if (item == null || !bind.isOutgoingOnly()) {
      return const SizedBox.shrink();
    }
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        visualDensity: VisualDensity.compact,
      ),
      onPressed: () => neoAttendHandler?.call(context, item),
      child: const Text('Atender'),
    ).marginOnly(right: 6);
  });
}
