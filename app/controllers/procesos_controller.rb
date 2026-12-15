# Procesos > Cafetería: checklists de abrir y cerrar de cada turno.
# Cada día empiezan vacías; lo de días pasados queda como historial.
class ProcesosController < ApplicationController
  MAX_PHOTO = SupplierPayment::MAX_PHOTO
  before_action :require_admin!, only: :historial
  before_action :load_checklist, only: [ :cafeteria, :set_lead ]

  def cafeteria
    @day = viewing_day
    @readonly = @day != Date.current
    @lead = ShiftLead.includes(:barista).find_by(day: @day, shift: ProcessTask.shift_for(@checklist, @day))

    # Checar es responsabilidad de cada barista: nunca bloquea; solo se avisa.
    # La primera entrada del turno queda como responsable (Attendance::Punch).
    @nobody_in = !@readonly && !AttendancePunch.exists?(day: @day, shift: ProcessTask.shift_for(@checklist, @day), kind: "entrada")

    # Sin responsable (nadie ha checado) o "Cambiar": se elige a mano.
    if !@readonly && (@lead.nil? || params[:cambiar].present?)
      @baristas = Barista.active.ordered.to_a
      return render :elegir_responsable
    end

    session[:proceso_checklist] = @checklist unless @readonly
    @state = Processes::DayChecklist.new(@checklist, @day)
    @summary = Processes::DayChecklist.summary(@day)[@day]
  end

  def set_lead
    barista = Barista.active.find_by(id: params[:barista_id])
    return redirect_to(procesos_cafeteria_path(@checklist), alert: "Elige al responsable del turno.") if barista.nil?

    lead = ShiftLead.find_or_initialize_by(day: Date.current, shift: ProcessTask.shift_for(@checklist))
    lead.update!(barista: barista, user: current_user)
    redirect_to procesos_cafeteria_path(@checklist)
  end

  # Marca o desmarca una tarea de hoy.
  def toggle
    task = ProcessTask.active.find(params[:id])
    check = ProcessCheck.find_or_initialize_by(day: Date.current, process_task: task)
    # En los cierres solo se marca subiendo la foto (#photo); aquí solo se desmarca.
    if task.photo_required? && !check.done?
      return redirect_to(procesos_cafeteria_path(task.checklist), alert: "Tómale foto a «#{task.title}» para marcarla.")
    end
    check.done_at = check.done? ? nil : Time.current
    check.user = current_user
    check.save!
    # Al desmarcar se borra la foto: para volver a marcarla hay que tomar otra.
    check.photo.purge_later if !check.done? && check.photo.attached?
    ChecadorBot.checklist_progress(task.checklist) if check.done?
    respond_checklist(task)
  end

  # Sube la foto de una tarea de cierre y la marca como hecha.
  def photo
    task = ProcessTask.active.find(params[:id])
    file = params[:photo]
    error =
      if !file.respond_to?(:content_type) then "Toma la foto para marcar «#{task.title}»."
      elsif !file.content_type.to_s.start_with?("image/") then "La foto debe ser una imagen."
      elsif file.size > MAX_PHOTO then "La foto pesa más de 15 MB."
      end
    return redirect_to(procesos_cafeteria_path(task.checklist), alert: error) if error

    check = ProcessCheck.find_or_initialize_by(day: Date.current, process_task: task)
    check.photo.attach(file)
    check.done_at = Time.current
    check.user = current_user
    check.save!
    ChecadorBot.checklist_progress(task.checklist)
    respond_checklist(task)
  end

  # Observación opcional de una tarea de hoy.
  def note
    task = ProcessTask.active.find(params[:id])
    check = ProcessCheck.find_or_initialize_by(day: Date.current, process_task: task)
    check.note = params[:note].to_s.strip.presence
    check.user ||= current_user
    check.save!
    respond_checklist(task)
  end

  def proximamente
    @title = params[:kind] == "almacen" ? "Proceso de almacén" : "Proceso de compras"
    @active = params[:kind] == "almacen" ? :procesos_almacen : :procesos_compras
  end

  # Backoffice: avance de cada turno en los últimos días.
  def historial
    @days = (0..13).map { |i| Date.current - i }
    @summary = Processes::DayChecklist.summary(@days)
    @leads = ShiftLead.includes(:barista).where(day: @days).group_by(&:day)
                      .transform_values { |ls| ls.index_by(&:shift) }
  end

  private

  def load_checklist
    @checklist = params[:checklist].presence || session[:proceso_checklist].presence || ProcessTask::CHECKLISTS.keys.first
    @checklist = ProcessTask::CHECKLISTS.keys.first unless ProcessTask::CHECKLISTS.key?(@checklist)
  end

  # Solo admin puede ver días pasados (?dia=2026-12-10), y solo para consultar.
  def viewing_day
    return Date.current unless admin? && params[:dia].present?
    Date.iso8601(params[:dia])
  rescue Date::Error
    Date.current
  end

  def respond_checklist(task)
    @state = Processes::DayChecklist.new(task.checklist)
    @summary = Processes::DayChecklist.summary(Date.current)[Date.current]
    @task = task
    respond_to do |format|
      format.turbo_stream { render :update_task }
      format.html { redirect_to procesos_cafeteria_path(task.checklist) }
    end
  end
end
