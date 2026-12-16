class BackofficeController < ApplicationController
  before_action :require_backoffice!

  def index
    @alerts = Ingredient.below_min.count
    @products_count = Product.count
    @ingredients_count = Ingredient.count
    @users_count = User.count
    @ai_enabled = Setting.get(:ai_enabled)
    debts = ArrivalTicket.debts
    @debt_total = debts.sum { |d| d[:total] }
    @debt_count = debts.size
  end
end
