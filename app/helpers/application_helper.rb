module ApplicationHelper
  # "Baristas" section: the same POS, charged at what each product costs us.
  # Extras and options are free there (we only know the product's cost).
  def staff_mode?
    @staff == true
  end

  def pos_base_price(product)
    staff_mode? ? product.cost.to_d : product.price.to_d
  end

  def pos_extra(amount)
    staff_mode? ? 0.to_d : amount.to_d
  end
end
