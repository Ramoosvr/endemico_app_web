# Ajustes > Baristas: los nombres que aparecen en "¿Quién eres?" al pedir cortesías.
# No se borran (sus pedidos los siguen nombrando): se desactivan.
class BaristaNamesController < ApplicationController
  require_section :ajustes

  def create
    barista = Barista.new(name: params[:name], position: (Barista.maximum(:position) || -1) + 1)
    if barista.save
      redirect_to ajustes_path(anchor: "baristas"), notice: "#{barista.name} agregada a Baristas."
    else
      redirect_to ajustes_path(anchor: "baristas"), alert: barista.errors.full_messages.to_sentence
    end
  end

  def toggle
    barista = Barista.find(params[:id])
    barista.update!(active: !barista.active)
    redirect_to ajustes_path(anchor: "baristas"),
                notice: barista.active ? "#{barista.name} vuelve a aparecer." : "#{barista.name} ya no aparece al elegir barista."
  end

  # Prende o apaga un día de descanso (Vision y Asistencia no la marcan como falta ese día).
  def rest_day
    barista = Barista.find(params[:id])
    wday = Integer(params[:wday], exception: false)
    return redirect_to(ajustes_path(anchor: "baristas"), alert: "Día no válido.") unless wday&.between?(0, 6)

    barista.toggle_rest_day!(wday)
    label = barista.rest_label
    redirect_to ajustes_path(anchor: "baristas"),
                notice: label ? "#{barista.name} descansa: #{label}." : "#{barista.name} ya no tiene día de descanso."
  end
end
