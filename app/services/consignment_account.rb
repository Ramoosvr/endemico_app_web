# La cuenta de un proveedor a consigna (Diego, 2 ene): se paga solo lo vendido.
#
#   se paga = lo que entregó y no se ha pagado − lo que se llevó − lo que queda
#
# Por producto. Lo que queda es el stock o, en el corte, lo que se contó: una
# pieza que falta cuenta como vendida. Se vende y se regresa primero lo más
# viejo, así que lo que queda es siempre lo último que entregó; por eso una
# pieza que ya estaba pagada no se vuelve a cobrar.
class ConsignmentAccount
  Line = Struct.new(:ingredient, :delivered, :returned, :left, :sold, :amount, :allocations, keyword_init: true) do
    def credit = [ -sold, 0.to_d ].max # piezas ya pagadas que siguen aquí o que nos deben
    def to_pay = [ sold, 0.to_d ].max
  end

  attr_reader :supplier

  def self.all
    names = SupplierTerms.all.values.select { |t| t["type"] == "consigna" }.map { |t| t["name"] }
    names.map { |n| new(n) }
  end

  def self.find(key) = all.find { |a| a.key == SupplierPayment.normalize(key) }

  def self.fmt(qty) = qty.to_d.round(3).to_s("F").sub(/\.?0+\z/, "").presence || "0"

  # left: { ingredient_id => piezas contadas }; sin él se usa el stock.
  def initialize(supplier, left: {})
    @supplier = supplier
    @left = left
  end

  def key = SupplierPayment.normalize(supplier)
  def day_name = SupplierTerms.day_name(supplier)
  def due_today? = SupplierTerms.consigna_due?(supplier)

  def tickets
    @tickets ||= ArrivalTicket.pending_payment.includes(:user, entradas: :ingredient).order(:created_at, :id)
                              .select { |t| SupplierPayment.normalize(t.supplier) == key }
  end

  def returns
    @returns ||= SupplierReturn.pending.includes(:ingredient, :user).order(:created_at).select { |r| r.supplier_key == key }
  end

  def lines
    @lines ||= entradas.group_by(&:ingredient).map { |ing, list| build_line(ing, list) }.sort_by { |l| l.ingredient.name }
  end

  # Saldos anteriores y otros cargos (envío) de las entregas que quedan saldadas.
  def extras
    @extras ||= begin
      settled = lines.select { |l| l.sold.positive? }.flat_map(&:allocations).to_h
      tickets.select { |t| t.extra_cost.to_d.positive? }.select do |t|
        unpaid(t).all? { |e| open_qty(e) <= settled.fetch(e.id, 0) }
      end
    end
  end

  def total = lines.sum(0.to_d, &:amount) + extras.sum(0.to_d) { |t| t.extra_cost.to_d }
  def any? = tickets.any? || returns.any?
  def oldest = tickets.first&.created_at

  # Lo que costaría vender 1, 2, 3… piezas más allá de lo que se llevó (la pantalla
  # del corte suma con esto mientras se escribe cuántas quedan).
  def prices(line)
    list = entradas.select { |e| e.ingredient == line.ingredient }
    (1..(line.delivered - line.returned).floor).map { |n| allocate(list, line.returned, n.to_d).first.round(2).to_f }
  end

  # Registra el corte y su pago. `counted` ajusta el stock a lo contado.
  # Devuelve el pago; con errores si algo falta.
  def pay!(payment, user:)
    SupplierPayment.transaction do
      lines.each do |l|
        diff = l.left - l.ingredient.stock.to_d
        l.ingredient.apply_movement!(diff, kind: "ajuste", user: user, note: "Corte a consigna de #{supplier}: se contaron #{self.class.fmt(l.left)}") if diff.nonzero?
      end
      paid = lines.select { |l| l.sold.positive? }
      data = paid.map do |l|
        { ingredient_id: l.ingredient.id, name: l.ingredient.name, unit: l.ingredient.unit, delivered: l.delivered.to_s, returned: l.returned.to_s,
          left: l.left.to_s, sold: l.sold.to_s, amount: l.amount.to_s, allocations: l.allocations.map { |id, q| [ id, q.to_s ] } }
      end
      data += extras.map { |t| { name: t.extra_note.presence || "Otros cargos", amount: t.extra_cost.to_s, allocations: [] } }
      cut = ConsignmentCut.new(supplier: supplier, user: user, total: total, lines: data)
      payment.assign_attributes(supplier: supplier, amount: total, description: "Corte a consigna: #{cut.summary}".truncate(200))
      raise ActiveRecord::Rollback unless payment.save

      cut.supplier_payment = payment
      cut.save!
      settle!(paid, payment)
    end
    payment.persisted?
  end

  private

  def entradas = @entradas ||= tickets.flat_map { |t| unpaid(t) }

  def unpaid(ticket)
    @annulled ||= InventoryMovement.annulled_entrada_ids
    ticket.unpaid_entradas(@annulled)
  end

  def open_qty(entrada) = entrada.quantity.to_d - entrada.consignment_settled_qty.to_d

  def build_line(ing, list)
    delivered = list.sum(0.to_d) { |e| open_qty(e) }
    returned = returns.select { |r| r.ingredient_id == ing.id }.sum(0.to_d) { |r| r.quantity.to_d }
    left = (@left[ing.id] || [ ing.stock.to_d, 0 ].max).to_d
    sold = delivered - returned - left
    amount, allocations = sold.positive? ? allocate(list, returned, sold) : [ 0.to_d, [] ]
    Line.new(ingredient: ing, delivered: delivered, returned: returned, left: left, sold: sold, amount: amount.round(2), allocations: allocations)
  end

  # De la entrega más vieja a la más nueva: primero lo que se llevó, luego lo vendido.
  def allocate(list, returned, sold)
    skip = returned
    need = sold
    amount = 0.to_d
    allocations = list.sort_by { |e| [ e.created_at, e.id ] }.filter_map do |e|
      free = open_qty(e)
      back = [ skip, free ].min
      skip -= back
      pay = [ need, free - back ].min
      need -= pay
      amount += pay * e.cost.to_d / e.quantity.to_d
      [ e.id, back + pay ] if (back + pay).positive?
    end
    [ amount, allocations ]
  end

  def settle!(paid, payment)
    paid.flat_map(&:allocations).each do |id, qty|
      e = InventoryMovement.find(id)
      settled = e.consignment_settled_qty.to_d + qty
      e.update_columns(consignment_settled_qty: settled, supplier_payment_id: (payment.id if settled >= e.quantity.to_d))
    end
    SupplierReturn.where(id: returns.select { |r| paid.any? { |l| l.ingredient.id == r.ingredient_id } }.map(&:id)).update_all(supplier_payment_id: payment.id)
    extras.each { |t| t.update_columns(supplier_payment_id: payment.id) }
    ArrivalTicket.settle!(payment.reload)
  end
end
