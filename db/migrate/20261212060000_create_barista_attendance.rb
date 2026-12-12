# Checador de baristas: cada barista da de alta el Face ID (o huella) de su celular
# como passkey, y checa entrada/salida escaneando el QR del iPad.
# Solo agrega tablas nuevas; no toca ventas, inventario ni caja.
class CreateBaristaAttendance < ActiveRecord::Migration[8.1]
  def change
    # Identificador estable para WebAuthn (no es el id de la tabla).
    add_column :baristas, :webauthn_id, :string
    add_index :baristas, :webauthn_id, unique: true

    create_table :barista_passkeys do |t|
      t.references :barista, null: false, foreign_key: { to_table: :baristas }
      t.string   :external_id, null: false
      t.text     :public_key, null: false
      t.bigint   :sign_count, null: false, default: 0
      t.string   :device_label
      t.datetime :last_used_at
      t.timestamps
    end
    add_index :barista_passkeys, :external_id, unique: true

    create_table :attendance_punches do |t|
      t.references :barista, null: false, foreign_key: { to_table: :baristas }
      t.references :barista_passkey, foreign_key: true
      t.string   :kind, null: false   # entrada | salida
      t.string   :shift, null: false  # manana | tarde
      t.date     :day, null: false
      t.datetime :punched_at, null: false
      t.timestamps
    end
    add_index :attendance_punches, [ :day, :barista_id ]
  end
end
