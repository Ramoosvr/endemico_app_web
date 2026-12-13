module Processes
  # Estado de un checklist en un día: tareas activas, cuáles están hechas y el avance.
  class DayChecklist
    attr_reader :checklist, :day, :tasks, :checks

    def initialize(checklist, day = Date.current)
      @checklist = checklist
      @day = day
      @tasks = ProcessTask.active.where(checklist: checklist).ordered.to_a
      @checks = ProcessCheck.where(day: day, process_task_id: @tasks.map(&:id)).index_by(&:process_task_id)
    end

    def label = ProcessTask.label_for(checklist)
    def shift = ProcessTask.shift_for(checklist, day)
    def total = tasks.size
    def check_for(task) = checks[task.id]
    def done?(task) = check_for(task)&.done? || false
    def done_count = tasks.count { |t| done?(t) }
    def complete? = total.positive? && done_count == total

    def percent
      return 0 if total.zero?
      (done_count * 100.0 / total).round
    end

    # Avance de los 4 checklists de varios días, en dos consultas.
    def self.summary(days)
      days = Array(days)
      totals = ProcessTask.active.group(:checklist).count
      done = ProcessCheck.done.where(day: days).joins(:process_task)
                         .merge(ProcessTask.active).group(:day, "process_tasks.checklist").count
      days.index_with do |day|
        ProcessTask::CHECKLISTS.keys.index_with do |key|
          total = totals[key].to_i
          d = done[[ day, key ]].to_i
          { done: d, total: total, percent: total.zero? ? 0 : (d * 100.0 / total).round }
        end
      end
    end
  end
end
