class CashCountsController < ApplicationController
  before_action :set_cash_count, only: :show

  def index
    scope = CashCount.includes(:user).recent
    scope = scope.where(user: current_user) unless can_see?(:caja)
    @counts = scope.limit(100)
    @today_aperturas = CashCount.aperturas.where(created_at: Date.current.all_day).includes(:user)
    @today_cierres   = CashCount.cierres.where(created_at: Date.current.all_day).includes(:user)

    wscope = CashWithdrawal.includes(:user).recent
    wscope = wscope.where(user: current_user) unless can_see?(:caja)
    @withdrawals = wscope.limit(50)
    @today_withdrawals = CashWithdrawal.valid.today.includes(:user)

    semana = Date.parse(params[:semana].to_s) rescue nil
    @pending_authorizations = admin? ? StockCountAttempt.pending.count : 0
    @week = EnvelopeWeek.for([ semana || Date.current, Date.current ].min)
  end

  def show
    @sales = nil
    if @cash_count.shift.present? && @cash_count.kind == "cierre"
      @sales = CashCount.sales_in_shift(@cash_count.created_at.to_date, @cash_count.shift)
    end
  end

  def new
    @kind  = params[:kind].to_s.presence_in(CashCount::KINDS) || "apertura"
    @shift = params[:shift].to_s.presence_in(CashCount::SHIFTS) || CashCount.current_shift
    @cash_count = CashCount.new(kind: @kind, shift: @shift)
    @sales = CashCount.sales_in_shift(Date.current, @shift) if @kind == "cierre"
    load_stock_items
  end

  def create
    @cash_count = current_user.cash_counts.build(cash_count_params)
    @cash_count.counted_stock = params.fetch(:stock_count, {}).permit(*CashCount::STOCK_COUNT_CODES).to_h
    if @cash_count.save
      PacoBot.cierre_saved(@cash_count) # recuerda la mercancía del turno sin pago
      redirect_to cash_count_path(@cash_count), notice: "Corte de #{@cash_count.kind_label.downcase} guardado: $#{format('%.2f', @cash_count.total)}. Código: #{@cash_count.code}.#{' Se guardó con diferencia.' unless @cash_count.cuadra?}"
    else
      StockCountAttempt.log!(@cash_count) if @cash_count.stock_mismatches.any?
      @kind  = @cash_count.kind
      @shift = @cash_count.shift || CashCount.current_shift
      @sales = CashCount.sales_in_shift(Date.current, @shift) if @kind == "cierre"
      load_stock_items
      render :new, status: :unprocessable_entity
    end
  end

  private

  def load_stock_items
    @week = EnvelopeWeek.current
    @supplier_cash = CashCount::SHIFTS.to_h { |s| [ s, CashCount.supplier_cash_in_shift(Date.current, s).to_f ] }
    @stock_items = CashCount.stock_count_items
    @stock_authorization = StockCountAttempt.current_for_corte
    @unpaid_entradas = CashCount::SHIFTS.to_h { |sh| [ sh, PacoBot.unpaid_in_shift(Date.current, sh) ] }
  end

  def set_cash_count
    @cash_count = can_see?(:caja) ? CashCount.find(params[:id]) : current_user.cash_counts.find(params[:id])
  end

  def cash_count_params
    permitted = [
      :kind, :shift, :notes, :sobre_reason,
      :sold_cash, :sold_card, :sold_usd, :sold_transfer, :cash_sobre
    ] + CashCount::DENOMINATIONS.map { |d| :"d#{d}" } +
      CashCount::USD_DENOMINATIONS.map { |d| :"usd#{d}" }
    params.require(:cash_count).permit(*permitted)
  end
end
