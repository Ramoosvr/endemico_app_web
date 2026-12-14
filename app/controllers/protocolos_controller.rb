# Protocolo: guiones de Atención al cliente y Ventas para que el barista los lea y siga.
class ProtocolosController < ApplicationController
  def show
    @kind  = params[:tipo]
    @guide = ProtocolGuide.find(@kind)
  end
end
