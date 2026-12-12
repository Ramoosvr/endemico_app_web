# Reglas de la app Endémico y su conexión con el POS

Documento vivo con las decisiones de Diego. Cuando algo cambie, se actualiza aquí.
Estado: ✅ ya funciona · 🛠️ en desarrollo · 📝 decidido, falta hacerlo.

## 1. Pedidos desde la app
- ✅ El cliente paga en la app antes de que se prepare: Apple Pay, tarjeta (Stripe) o saldo de la app. En la caja no se cobra nada.
- ✅ El pedido entra al POS solo cuando ya está pagado.
- ✅ El POS puede abrir o cerrar los pedidos de la app (interruptor en "Pedidos de la app").
- ✅ Los precios del menú de la app salen del POS (el POS los sincroniza).

## 2. En la barra (POS)
- ✅ Botón "📱 Pedidos app" junto a "☕ Pruebas y cortesías", con un contador de pedidos nuevos.
- ✅ Suena cuando llega un pedido, y vuelve a sonar cada 2 minutos mientras alguno siga en "Nuevos".
- ✅ Los pedidos de la app también salen en Pendientes, junto con los normales, marcados "PEDIDO APP".
- ✅ Flujo: Nuevo → Preparando → Listo → Entregado. El barista tiene que tocar "Entregado".
- ✅ Al registrarse el pedido se descuenta el inventario, igual que una venta normal.

## 3. Recoger el pedido
- ✅ Se identifica como "APP #número + nombre del cliente". No hay QR para recoger.
- ✅ En la app, cuando está listo, se ve el número de pedido grande con el nombre.
- ✅ La barra del pedido en curso usa un color de la paleta y tiene un puntito "en vivo".
- 🛠️ Avisos al celular del cliente: "Estamos preparando tu pedido" y "¡Tu pedido está listo!". No llegan en Expo Go; se necesita una versión de desarrollo de la app o la de TestFlight.

## 4. Cuando algo no se puede preparar
No debería pasar: el stock se tiene que cuidar. Si pasa:
- ✅ El barista toca "No se puede", marca la bebida y qué falta: una opción (ej. "Leche: avena") o la bebida completa, y escribe el motivo, que ve el cliente.
- ✅ Si falta una opción: al cliente le sale "Una disculpa, por el momento no contamos con leche de avena. Elige otra leche." Solo ve las otras opciones de esa misma bebida. No se le cobra ni se le devuelve diferencia.
- ✅ Si no acepta, o falta la bebida completa, elige entre:
  - otra bebida, la que él quiera del menú (sin pagar diferencia), o
  - que le devuelvan su dinero (ver sección 5), y además la app le regala una bebida en Recompensas por las molestias.
- ✅ Tiene 5 minutos para elegir. Si no contesta, solo se le devuelve el dinero (sin bebida de regalo).
- ✅ Los insumos de la bebida que no se hizo regresan al stock. Lo que elija entra al POS como pedido nuevo, vuelve a sonar y lleva la nota "🔄 Cambio: Leche Avena → Almendra" o "🔄 Cambio: antes …".
- ✅ En el POS queda anotado a dónde se fue el dinero y si hubo bebida de cortesía.

## 5. Devoluciones
- ✅ "Devolver el dinero" desde el POS: un barista que no es admin necesita el PIN de un admin.
- ✅ El cliente elige a dónde le regresa el dinero: a su saldo (wallet) de la app, que es inmediato, o a su método de pago original (tarjeta / Apple Pay), que tarda lo que tarde el banco.
- ✅ Lo pagado con saldo regresa al saldo. Lo pagado con tarjeta regresa a la tarjeta por Stripe, salvo que el cliente pida que vaya a su saldo.

## 6. Sellos y saldo
- ✅ Los sellos se dan cuando el pedido se paga.
- ✅ En la caja: sellos, canjes y devoluciones desde el POS.
- ✅ El botón "📱 Saldo de la app" (QR que cambia cada 30 s) se queda, para cobrar en la caja con el saldo de la app.

## 7. Seguridad y cómo se publica
- La llave POS_LOYALTY_SECRET solo la tienen Supabase y Fly (y `~/pos-llave.txt` para el POS de prueba). Nunca se escribe en el chat.
- Las funciones de Supabase (pos-orders, pos-loyalty) solo se publican cuando Diego lo pide con sus palabras.
- Nada se prueba en el POS en vivo con ventas reales. Se prueba en la copia de prueba (`~/Developer/ENDEMICO-POS-prueba-app`).
- Stripe sigue en modo de prueba hasta antes de subir la app a la App Store.

## 8. Modo pruebas (antes de lanzar la app)
- ✅ pos-orders tiene `TEST_ONLY = true`: solo el POS que manda el header `x-pos-test: 1` recibe y maneja pedidos de la app. Es el POS de prueba de la Mac, que lo manda con `APP_TEST_POS=1` desde `local/arrancar-prueba-app.sh`.
- ✅ El POS de la cafetería (live) ve la bandeja vacía y no se lleva pedidos de prueba. Sellos, saldo y precios siguen funcionando.
- 📝 Al lanzar la app: poner `TEST_ONLY = false` en pos-orders y volver a publicarla, con el OK de Diego.
- Historial: el 12 dic 2026 live registró los pedidos de prueba #14 y #15 (ventas 811 y 812). Se anularon en live sin merma, con respaldo previo.
