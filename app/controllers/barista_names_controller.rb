# Ajustes > Baristas: los nombres que aparecen en "¿Quién eres?" al pedir cortesías.
# No se borran (sus pedidos los siguen nombrando): se desactivan.
class BaristaNamesController < ApplicationController
  before_action :require_admin!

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
end
