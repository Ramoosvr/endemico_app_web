# "Llegó mercancía": baristas and admins add incoming stock of existing
# insumos, picking section -> insumo -> brand from lists (no free text).
# Each entry is an inventory movement of kind "compra" signed by the user;
# Matriz picks up the new stock on its next sync. Aderezos prepared in the
# café are left out: they come in through Preparación.
class EntradasController < ApplicationController
  ANNUL_NOTE = "Anulación de entrada #".freeze
  # Package units in Matriz -> the insumo's unit. Packages are offered only
  # when both match, so a wrong unit in Matriz can't multiply the stock.
  PACKAGE_UNITS = { "gr" => "g", "g" => "g", "kg" => "kg", "ml" => "ml", "l" => "l",
                    "pza" => "pza", "pieza" => "pza", "piezas" => "pza" }.freeze
  NO_BRAND = "Sin marca".freeze

  before_action :require_admin!, only: :anular

  def index
    @catalog = catalog
    @selected_section = params[:seccion].presence
    @entries = InventoryMovement.where(kind: "compra").where("quantity > 0")
                                .recent.includes(:ingredient, :user).limit(40)
    @annulled = annulled_ids
  end

  def create
    ingredient = Ingredient.active.find_by(id: params[:ingredient_id])
    if ingredient.nil? || ingredient.section_label != params[:section].to_s ||
       brand_of(ingredient) != params[:brand].to_s
      return redirect_to entradas_path, alert: "Elige sección, insumo y marca de las listas."
    end
    if prepared_ids.include?(ingredient.id)
      return redirect_to entradas_path(seccion: ingredient.section_label),
                         alert: "#{ingredient.name} se prepara aquí: regístralo en Preparación, no en Llegó mercancía."
    end

    amount = number(params[:amount])
    if amount.nil? || amount <= 0
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "Escribe cuánto llegó."
    end

    size = package_size(ingredient)
    by_package = params[:mode] == "paquetes" && size
    total = by_package ? amount * size : amount
    detail = by_package ? "#{fmt(amount)} paq. de #{fmt(size)} #{ingredient.unit}" : "#{fmt(amount)} #{ingredient.unit}"
    note = [ "Llegó mercancía: #{detail}", params[:note].to_s.strip.presence ].compact.join(" · ")

    ingredient.apply_movement!(total, kind: "compra", user: current_user, note: note.truncate(250))
    redirect_to entradas_path(seccion: ingredient.section_label),
                notice: "Listo: +#{fmt(total)} #{ingredient.unit} de #{ingredient.name}. Stock: #{fmt(ingredient.reload.stock)} #{ingredient.unit}."
  end

  # Admin only. Never deletes: adds the same amount back out, signed by the
  # admin, so the history shows both the mistake and the fix.
  def anular
    entry = InventoryMovement.find_by(id: params[:id], kind: "compra")
    if entry.nil? || !entry.quantity.positive? || annulled_ids.include?(entry.id)
      return redirect_to entradas_path, alert: "Esa entrada no se puede anular (o ya estaba anulada)."
    end

    entry.ingredient.apply_movement!(-entry.quantity, kind: "compra", user: current_user,
                                     note: "#{ANNUL_NOTE}#{entry.id}")
    redirect_to entradas_path, notice: "Entrada anulada: −#{fmt(entry.quantity)} #{entry.ingredient.unit} de #{entry.ingredient.name}."
  end

  private

  # Aderezos made in the café (Pesto, Chipotle: they have a preparation
  # recipe) only come in through Preparación, never as a purchase.
  def prepared_ids
    @prepared_ids ||= PreparationLine.distinct.pluck(:output_ingredient_id).to_set
  end

  def catalog
    Ingredient.by_section.where.not(id: prepared_ids.to_a).to_a.group_by(&:section_label).map do |section, items|
      {
        section: section,
        items: items.map do |i|
          { id: i.id, name: i.name, brand: brand_of(i), unit: i.unit,
            stock: i.stock.to_f.round(3), package: package_size(i)&.to_f }
        end
      }
    end
  end

  def brand_of(ingredient)
    b = ingredient.brand.to_s.strip
    b.blank? || b == "—" || b == "-" ? NO_BRAND : b
  end

  def package_size(ingredient)
    size = ingredient.package_size.to_d
    return nil unless size > 1
    PACKAGE_UNITS[ingredient.package_unit.to_s.strip.downcase] == ingredient.unit ? size : nil
  end

  def annulled_ids
    InventoryMovement.where(kind: "compra").where("note LIKE ?", "#{ANNUL_NOTE}%")
                     .pluck(:note).map { |n| n[/#(\d+)/, 1].to_i }
  end

  def number(raw)
    s = raw.to_s.strip.delete(",")
    return nil if s.blank?
    BigDecimal(s)
  rescue ArgumentError
    nil
  end

  def fmt(x)
    ActiveSupport::NumberHelper.number_to_delimited(x.to_d.round(3).to_s("F").sub(/\.0+\z/, ""))
  end
end
