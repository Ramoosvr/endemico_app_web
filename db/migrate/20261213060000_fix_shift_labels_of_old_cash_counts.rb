# Cortes #14, #16 y #18 se hicieron cuando el servidor todavía usaba la hora
# UTC (antes del 27 nov) y quedaron con el turno equivocado:
# - #14 (26 nov 2:21 pm) dice "cierre tarde": era el cierre de la mañana.
# - #16 (26 nov 9:25 pm) dice "apertura mañana" (del 27): era el cierre de la
#   tarde del 26.
# - #18 (27 nov 2:16 pm) dice "cierre tarde": era el cierre de la mañana.
# Solo cambia la etiqueta (tipo, turno y la letra M/T del código). No toca el
# dinero contado, billetes, lo capturado por la barista, pedidos ni pagos.
# Las ventas del sistema de cada corte se calculan al verlo con su turno, así
# que con la etiqueta correcta ya salen las del turno real.
# Cada fila solo se cambia si sigue exactamente como estaba.
class FixShiftLabelsOfOldCashCounts < ActiveRecord::Migration[8.1]
  FIXES = [
    { id: 14, from: { kind: "cierre",   shift: "tarde",  code: "2611-T-6UAC" },
              to:   { kind: "cierre",   shift: "manana", code: "2611-M-6UAC" } },
    { id: 16, from: { kind: "apertura", shift: "manana", code: "2611-M-RFJE" },
              to:   { kind: "cierre",   shift: "tarde",  code: "2611-T-RFJE" } },
    { id: 18, from: { kind: "cierre",   shift: "tarde",  code: "2711-T-P9RT" },
              to:   { kind: "cierre",   shift: "manana", code: "2711-M-P9RT" } }
  ].freeze

  def up
    FIXES.each { |f| relabel(f[:id], f[:from], f[:to]) }
  end

  def down
    FIXES.each { |f| relabel(f[:id], f[:to], f[:from]) }
  end

  private

  def relabel(id, from, to)
    execute <<~SQL
      UPDATE cash_counts
      SET kind = #{quote(to[:kind])}, shift = #{quote(to[:shift])}, code = #{quote(to[:code])}
      WHERE id = #{id.to_i} AND kind = #{quote(from[:kind])} AND shift = #{quote(from[:shift])}
        AND code = #{quote(from[:code])}
    SQL
  end
end
