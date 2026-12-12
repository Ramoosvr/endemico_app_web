# Procesos de cafetería: checklists de abrir/cerrar por turno, tomadas del Excel
# "Checklist_Endemico". Solo agrega tablas nuevas; no toca ventas, inventario ni caja.
class CreateCafeProcesses < ActiveRecord::Migration[8.1]
  TASKS = {
    "abrir_manana" => [
      "Llegar puntualmente y registrar entrada.",
      "Encender luces, aire acondicionado y equipos necesarios.",
      "Encender máquina de espresso y molino.",
      "Verificar que la máquina de café funcione correctamente.",
      "Revisar limpieza general del establecimiento.",
      "Preparar caja y verificar fondo inicial.",
      "Encender sistema de ventas o terminal de cobro.",
      "Colocar menú y material de atención al cliente.",
      "Sanitizar utensilios y superficies de trabajo.",
      "Preparar estación de café y organizar accesorios.",
      "Verificar calibración y molienda del café.",
      "Revisar existencia de leche, bebidas vegetales y jarabes.",
      "Preparar hielo, vasos, tapas, popotes y servilletas.",
      "Revisar inventario de panadería, postres y alimentos.",
      "Preparar ingredientes y complementos necesarios.",
      "Verificar funcionamiento de refrigeradores y congeladores.",
      "Revisar fechas de caducidad y etiquetado de productos.",
      "Limpiar cristales, puertas y superficies visibles.",
      "Verificar que baños estén limpios y abastecidos.",
      "Colocar música ambiental y preparar el establecimiento."
    ],
    "cerrar_manana" => [
      "Limpiar y sanitizar mesas, barra y superficies.",
      "Lavar y guardar utensilios utilizados.",
      "Limpiar portafiltro, grupo y lanza de vapor de la máquina de espresso.",
      "Vaciar y limpiar cajón de residuos de café.",
      "Limpiar molino y área de preparación.",
      "Lavar jarras de leche y accesorios.",
      "Guardar correctamente ingredientes y alimentos.",
      "Etiquetar productos abiertos con fecha y hora.",
      "Revisar y almacenar productos refrigerados.",
      "Limpiar refrigeradores por fuera y verificar que queden cerrados.",
      "Barrer y trapear pisos.",
      "Retirar basura y colocar bolsas nuevas.",
      "Limpiar baños y reponer papel y jabón.",
      "Limpiar mesas y sillas para el siguiente turno.",
      "Contabilizar y registrar productos faltantes.",
      "Registrar mermas, desperdicios y productos agotados.",
      "Realizar corte de caja correspondiente al turno.",
      "Registrar ventas y reportar diferencias de efectivo.",
      "Informar al turno de la tarde sobre pendientes y faltantes.",
      "Dejar lista la estación para el siguiente turno."
    ],
    "abrir_tarde" => [
      "Registrar entrada y recibir indicaciones del turno matutino.",
      "Revisar pendientes y novedades de la cafetería.",
      "Verificar fondo de caja y sistema de ventas.",
      "Revisar que la barra esté limpia y organizada.",
      "Verificar funcionamiento de máquina de espresso y molino.",
      "Revisar calibración del café si es necesario.",
      "Limpiar y acomodar estación de bebidas.",
      "Revisar existencia de leche, jarabes y otros ingredientes.",
      "Reabastecer vasos, tapas, servilletas y popotes.",
      "Revisar inventario de postres, panadería y alimentos.",
      "Verificar fechas de caducidad y etiquetado.",
      "Revisar hielo y preparar más si es necesario.",
      "Verificar refrigeradores y temperaturas.",
      "Limpiar mesas, sillas y barra.",
      "Revisar limpieza de pisos y baños.",
      "Reponer jabón, papel y otros suministros.",
      "Vaciar botes de basura si están llenos.",
      "Verificar que el menú y precios estén visibles.",
      "Preparar música y ambiente del establecimiento.",
      "Confirmar que todo esté listo para atender clientes."
    ],
    "cerrar_tarde" => [
      "Realizar última revisión de pedidos y clientes.",
      "Limpiar y sanitizar mesas, barra y superficies.",
      "Lavar y guardar todos los utensilios.",
      "Realizar limpieza completa de máquina de espresso.",
      "Limpiar molino y accesorios de café.",
      "Vaciar y limpiar cajón de residuos de café.",
      "Limpiar jarras, licuadoras y equipos utilizados.",
      "Guardar y etiquetar todos los ingredientes.",
      "Almacenar correctamente leche, alimentos y postres.",
      "Revisar fechas de caducidad y registrar mermas.",
      "Realizar inventario de productos restantes.",
      "Registrar productos agotados y faltantes.",
      "Limpiar refrigeradores y congeladores por fuera.",
      "Barrer y trapear todo el establecimiento.",
      "Limpiar y desinfectar baños.",
      "Retirar basura de todas las áreas.",
      "Lavar y guardar trapos y materiales de limpieza.",
      "Realizar corte final de caja.",
      "Registrar ventas, gastos y diferencias de caja.",
      "Apagar equipos que no deban permanecer encendidos.",
      "Verificar que refrigeradores y congeladores queden conectados.",
      "Apagar luces, música y aire acondicionado.",
      "Cerrar llaves de agua y verificar que no existan fugas.",
      "Revisar puertas y ponerles llave.",
      "Dejar llaves en la cajita de afuera."
    ]
  }.freeze

  def up
    # Tareas de cada checklist (editables en Backoffice > Procesos).
    create_table :process_tasks do |t|
      t.string  :checklist, null: false
      t.string  :title, null: false
      t.integer :position, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :process_tasks, [ :checklist, :position ]

    # Responsable de cada turno (mañana / tarde) por día.
    create_table :shift_leads do |t|
      t.date       :day, null: false
      t.string     :shift, null: false
      t.references :barista, null: false, foreign_key: { to_table: :baristas }
      t.references :user, foreign_key: true
      t.timestamps
    end
    add_index :shift_leads, [ :day, :shift ], unique: true

    # Tarea marcada como hecha (y/o con observación) en un día.
    create_table :process_checks do |t|
      t.date       :day, null: false
      t.references :process_task, null: false, foreign_key: true
      t.datetime   :done_at
      t.text       :note
      t.references :user, foreign_key: true
      t.timestamps
    end
    add_index :process_checks, [ :day, :process_task_id ], unique: true

    now = Time.current
    TASKS.each do |checklist, titles|
      titles.each_with_index do |title, i|
        execute ActiveRecord::Base.sanitize_sql_array(
          [ "INSERT INTO process_tasks (checklist, title, position, active, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
            checklist, title, i, true, now, now ]
        )
      end
    end
  end

  def down
    drop_table :process_checks
    drop_table :shift_leads
    drop_table :process_tasks
  end
end
