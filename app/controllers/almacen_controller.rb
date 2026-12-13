# Procesos › Almacén: conteo diario (lunes a sábado) e inventario completo (domingo).
# Todo vive aquí (Diego, 13 dic): contar, revisar, cerrar, editar la lista e historial.
class AlmacenController < ApplicationController
  before_action :require_admin!, only: [ :lista, :update_item, :historial, :detalle ]
  before_action :require_barista!, only: [ :contar, :save_line, :revisar, :motivo, :cerrar ]
  before_action :load_today, only: [ :contar, :save_line, :revisar, :motivo, :cerrar ]

  def index
    @week = StockCount.week_status
    @today = StockCount.for_day
    @kind = StockCount.kind_for(Date.current)
    @total = @today&.total || StockCount.items_for(@kind).size
    @closed_day = Time.current >= StockCount.deadline_for(Date.current)
    @barista = current_barista
    @corte = CashCount.where(created_at: Date.current.all_day).where.not(stock_counts: nil).order(:created_at).last
  end

  # Elige quién cuenta (se recuerda el resto del día en este iPad).
  def quien
    @baristas = Barista.active.ordered.to_a
  end

  def set_quien
    barista = Barista.active.find_by(id: params[:barista_id])
    return redirect_to(almacen_quien_path, alert: "Elige quién va a contar.") if barista.nil?
    session[:almacen_barista] = { "day" => Date.current.iso8601, "id" => barista.id }
    redirect_to almacen_contar_path
  end

  def contar
    @groups = Almacen::Counting.groups(@count)
    @group = params[:familia].presence
    @group = first_pending_group if @group.nil? || @groups.none? { |name, _| slug(name) == @group }
    @items = @groups.find { |name, _| slug(name) == @group }&.last || []
  end

  # Guarda un insumo: "Sí, hay eso" (confirmar) o la corrección.
  def save_line
    ing = @count.items.find { |i| i.id == params[:ingredient_id].to_i }
    return head(:not_found) if ing.nil?

    ing.reload
    system = ing.stock.to_d
    confirmed = params[:confirmar].present?
    counted = confirmed ? [ system, 0 ].max : Almacen::Counting.counted_from(ing, params)
    @warning = nil
    if !confirmed && params[:seguro].blank? && StockCountLine.suspicious?(ing, system, counted)
      @warning = { counted: counted, text: "Es mucha diferencia: #{Almacen::Counting.diff_text(ing, counted - system)}. Vuelve a contar y guarda otra vez para confirmar." }
    else
      line = @count.lines.find_or_initialize_by(ingredient: ing)
      line.assign_attributes(system_qty: system, counted_qty: counted, confirmed: confirmed,
                             barista: current_barista, user: current_user)
      line.reason = nil unless line.needs_reason?
      line.save!
    end
    @count.reset_cache!
    @ing = ing
    @open = @warning.present?
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to almacen_contar_path(familia: params[:familia]) }
    end
  end

  def revisar
    @count.reset_cache!
    @lines = @count.lines_needing_reason.sort_by { |l| l.estimated_value }
    @ok = @count.lines.size - @lines.size
  end

  def motivo
    line = @count.lines.find(params[:id])
    line.update!(reason: params[:reason].to_s.strip.presence) if line.reasons.include?(params[:reason])
    redirect_to almacen_revisar_path(anchor: "linea-#{line.id}")
  end

  def cerrar
    errors = @count.close!(user: current_user)
    if errors.any?
      redirect_to almacen_revisar_path, alert: errors.join(" ")
    else
      redirect_to almacen_path, notice: "#{@count.label} guardado. Merma: $#{format('%.0f', @count.merma_value)}."
    end
  end

  # --- Solo admin ---

  def lista
    @sections = Ingredient.active.where.not(external_id: StockCount.corte_codes).by_section.group_by(&:section_label)
    @daily = Ingredient.active.where(daily_count: true).count
  end

  def update_item
    ing = Ingredient.active.find(params[:id])
    attrs = params.require(:ingredient).permit(:daily_count, :count_mode, :count_unit_size, :count_tolerance)
    attrs[:count_mode] = nil unless Almacen::Counting::MODES.include?(attrs[:count_mode])
    if ActiveModel::Type::Boolean.new.cast(attrs[:daily_count]) && !ing.daily_count
      attrs[:daily_count_position] = Ingredient.maximum(:daily_count_position).to_i + 1
    end
    ing.update!(attrs)
    redirect_to almacen_lista_path(anchor: "ing-#{ing.id}"), notice: "#{ing.name}: guardado."
  end

  def historial
    @counts = StockCount.recent.includes(:barista, :user).limit(60)
  end

  def detalle
    @count = StockCount.find(params[:id])
    @lines = @count.lines.includes(:ingredient, :barista).sort_by { |l| [ l.diff.zero? ? 1 : 0, l.value.to_d ] }
  end

  private

  def slug(name) = Almacen::Counting.slug(name)
  helper_method :slug

  def load_today
    @count = StockCount.open_today!(user: current_user, barista: current_barista)
    @count.update!(barista: current_barista) if @count.barista.nil? && current_barista
    return if @count.countable?
    redirect_to almacen_path, alert: (@count.closed? ? "El conteo de hoy ya está guardado." : "El conteo de hoy cerró a las 11 PM.")
  rescue StockCount::ClosedDay
    redirect_to almacen_path, alert: "El conteo de hoy cerró a las 11 PM."
  end

  def current_barista
    pick = session[:almacen_barista]
    return nil unless pick.is_a?(Hash) && pick["day"] == Date.current.iso8601
    @current_barista ||= Barista.active.find_by(id: pick["id"])
  end
  helper_method :current_barista

  def require_barista!
    redirect_to almacen_quien_path if current_barista.nil? && Barista.active.exists?
  end

  def first_pending_group
    pending = @count.pending_items.map(&:id)
    name = @groups.find { |_, items| items.any? { |i| pending.include?(i.id) } }&.first || @groups.first&.first
    slug(name)
  end
end
