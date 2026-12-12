# Backoffice > Procesos > Tareas: editar las tareas de cada checklist.
# Las tareas no se borran (los días pasados las siguen nombrando): se quitan.
class ProcessTasksController < ApplicationController
  before_action :require_admin!
  before_action :load_checklist, only: [ :index, :create ]
  before_action :load_task, only: [ :update, :move, :toggle ]

  def index
    @tasks = ProcessTask.where(checklist: @checklist).ordered.to_a
  end

  def create
    task = ProcessTask.new(checklist: @checklist, title: params[:title],
                           position: (ProcessTask.where(checklist: @checklist).maximum(:position) || -1) + 1)
    if task.save
      redirect_to procesos_tareas_path(checklist: @checklist), notice: "Tarea agregada."
    else
      redirect_to procesos_tareas_path(checklist: @checklist), alert: task.errors.full_messages.to_sentence
    end
  end

  def update
    if @task.update(title: params[:title])
      redirect_to procesos_tareas_path(checklist: @task.checklist), notice: "Tarea guardada."
    else
      redirect_to procesos_tareas_path(checklist: @task.checklist), alert: @task.errors.full_messages.to_sentence
    end
  end

  # Sube o baja una tarea un lugar dentro de su checklist.
  def move
    tasks = ProcessTask.where(checklist: @task.checklist).ordered.to_a
    i = tasks.index(@task)
    j = params[:dir] == "up" ? i - 1 : i + 1
    if j.between?(0, tasks.size - 1)
      tasks[i], tasks[j] = tasks[j], tasks[i]
      ProcessTask.transaction { tasks.each_with_index { |t, pos| t.update_column(:position, pos) } }
    end
    redirect_to procesos_tareas_path(checklist: @task.checklist, anchor: "tarea-#{@task.id}")
  end

  def toggle
    @task.update!(active: !@task.active)
    redirect_to procesos_tareas_path(checklist: @task.checklist),
                notice: @task.active ? "La tarea vuelve al checklist." : "Tarea quitada del checklist."
  end

  private

  def load_checklist
    @checklist = params[:checklist].presence_in(ProcessTask::CHECKLISTS.keys) || ProcessTask::CHECKLISTS.keys.first
  end

  def load_task
    @task = ProcessTask.find(params[:id])
  end
end
