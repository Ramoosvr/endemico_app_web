# Protocolo: guiones de Atención al cliente y Ventas para los baristas.
# Es contenido fijo (no vive en la base de datos). Para cambiar un texto se edita aquí.
#
# Cada paso tiene líneas:
#   say:  lo que dice el barista (se muestra como globo de diálogo)
#   do:   una acción (qué hacer)
#   tip:  una nota corta
# En los textos, {nombre}, {bebida}, {total}… se pintan como un hueco para llenar.
class ProtocolGuide
  KINDS = %w[atencion ventas].freeze

  GUIDES = {
    "ventas" => {
      label: "Ventas",
      kicker: "Protocolo de",
      title: "Ventas",
      art: :barista,
      rules: [
        "Habla de usted a las personas mayores.",
        "Usa palabras que antojen: «recién llegado», «nuestro favorito», «te va a encantar».",
        "Recomienda UNA cosa a la vez, sin presionar.",
        "En cuanto el cliente elija, repite su orden."
      ],
      steps: [
        {
          key: "interactuar", title: "Interactuar", icon: "👋", art: :barista,
          lines: [
            { say: "¡Hola! Bienvenido a Endémico." },
            { say: "¿Cómo va tu día?" },
            { say: "¿Qué se te antoja hoy? Si quieres, te recomiendo algo.", note: "sonriendo" },
            { tip: "Si duda: «Nuestro favorito es el Caramel macchiato, $105. Y si hace calor, el Iced dirty chai, $135, está buenísimo.»" }
          ]
        },
        {
          key: "cafe", title: "Upselling café", icon: "☕", art: :cup, pair: true,
          lines: [
            { say: "¿Caliente o frío tu {bebida}?" },
            { say: "¿Te lo hago grande, de 16 oz?" },
            { say: "¿Con qué leche? Entera, deslactosada light, o vegetal: avena, almendra, coco o soya.", note: "vegetal +$10" },
            { say: "¿Le ponemos un toque de vainilla, avellana o caramelo sugar free?", note: "+$10 por pump" },
            { say: "¿Lo quieres más cargado? Le pongo un shot extra.", note: "+$30" },
            { say: "¿Le agregamos proteína, vainilla o chocolate?", note: "+$50 · latte, chai, smoothie, frappé" }
          ]
        },
        {
          key: "comida", title: "Upselling comida", icon: "🥐", art: :pan, pair: true,
          lines: [
            { say: "¿Te gustaría acompañarlo con algo?" },
            { say: "Tenemos pan dulce: concha, oreja, strudel, chocolatín o muffin.", note: "$60" },
            { say: "Un rol de canela con tu {bebida} es la mejor combinación.", note: "$95" },
            { say: "Si vienes con hambre, el sándwich está riquísimo: en baguette, bagel o masa madre.", note: "$135" },
            { say: "También hay pie de guayaba, queso o plátano, y pan de plátano.", note: "$95 · $65" },
            { tip: "Si en el POS sale «agotado», no lo ofrezcas: recomienda otro." }
          ]
        },
        {
          key: "cerrar", title: "Cerrar la venta", icon: "🧾", art: :ticket,
          lines: [
            { say: "¿A nombre de quién pongo la orden?" },
            { say: "Te confirmo: {orden}, a nombre de {nombre}. ¿Es correcto?" },
            { say: "Serían {total}." },
            { say: "¿Efectivo, tarjeta o dólares?" },
            { say: "¿Tienes la app de Endémico? Te pongo tu sello.", note: "escanea su QR o su teléfono" },
            { tip: "Si no la tiene: «Bájala: con cada bebida juntas un sello y al llenar tu tarjeta, la bebida va por nuestra cuenta.»" },
            { say: "¡Excelente, {nombre}! En cuanto esté listo te aviso." }
          ]
        },
        {
          key: "cortesia", title: "Cortesía", icon: "💛", art: :wave,
          lines: [
            { say: "Aquí está tu {bebida}, {nombre}. ¡Que lo disfrutes!" },
            { say: "¿Hay algo más en lo que te pueda ayudar?" },
            { say: "¡Que tengas un excelente día, gracias por visitarnos!" },
            { do: "Despide otra vez al cliente antes de que salga por la puerta." },
            { say: "¡Hasta luego, {nombre}!" }
          ]
        }
      ]
    },

    "atencion" => {
      label: "Atención al cliente",
      kicker: "Protocolo de",
      title: "Atención al cliente",
      art: :barista,
      rules: [
        "Saluda en menos de 10 segundos, aunque estés preparando.",
        "Sonríe y mira a los ojos.",
        "Llama al cliente por su nombre.",
        "Celular guardado frente al cliente.",
        "Barra limpia y ordenada, siempre.",
        "Nunca digas «no hay» sin dar otra opción."
      ],
      steps: [
        {
          key: "recibir", title: "Recibir", icon: "👋", art: :barista,
          lines: [
            { say: "¡Hola! Bienvenido a Endémico. ¿Qué se te ofrece?" },
            { say: "¡Hola! En un momento te atiendo.", note: "si hay fila o estás preparando" },
            { say: "Hi! Welcome to Endémico. What can I get you today?", note: "si habla inglés" }
          ]
        },
        {
          key: "escuchar", title: "Escuchar y pedir", icon: "👂", art: :cup, pair: true,
          lines: [
            { do: "Escucha sin interrumpir. Si no sabe qué pedir, pregúntale qué le gusta: ¿dulce, fuerte, frío?" },
            { say: "¿A nombre de quién pongo tu orden?" },
            { say: "Te confirmo: {orden}. ¿Es correcto?" },
            { tip: "Si algo se acabó: «Se nos terminó la concha, pero el strudel está muy rico. ¿Te lo pongo?»" }
          ]
        },
        {
          key: "esperar", title: "Mientras espera", icon: "⏳", art: :pan, pair: true,
          lines: [
            { do: "Prepara en orden de llegada y revisa Pendientes." },
            { say: "Va en camino, {nombre}. Gracias por tu paciencia.", note: "si tarda más de lo normal" },
            { do: "Pedidos de la app: cuando suene el timbre, toca Preparando. Al entregar, di el número APP y el nombre, y toca Entregado." }
          ]
        },
        {
          key: "entregar", title: "Entregar", icon: "🤲", art: :ticket,
          lines: [
            { say: "{nombre}, aquí está tu {bebida}. ¡Que lo disfrutes!" },
            { do: "Entrégalo con las dos manos, con tapa y manga si es caliente." },
            { say: "¿Todo bien con tu bebida?", note: "si se queda en la barra" }
          ]
        },
        {
          key: "problema", title: "Si algo sale mal", icon: "🛟", art: :heart,
          lines: [
            { do: "Escucha todo sin interrumpir y sin discutir." },
            { say: "Tienes toda la razón, perdón. Te lo preparo de nuevo ahorita." },
            { do: "Si hay que cambiar o devolver, pregunta si la bebida ya se preparó: sí → merma; no → regresa a inventario." },
            { tip: "Para devolver dinero o cambiar el pago, avisa al encargado (Pendientes › Editar pago, con PIN)." }
          ]
        },
        {
          key: "despedir", title: "Despedir", icon: "💛", art: :wave,
          lines: [
            { say: "¿Hay algo más en lo que te pueda ayudar?" },
            { say: "¡Gracias por visitarnos, {nombre}! Que tengas un excelente día." },
            { do: "Despídelo otra vez antes de que salga por la puerta." }
          ]
        }
      ]
    }
  }.freeze

  def self.find(kind)
    GUIDES.fetch(kind)
  end

  def self.nav_key(kind)
    :"protocolo_#{kind}"
  end
end
