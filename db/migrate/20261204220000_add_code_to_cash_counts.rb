# Código único de cada corte ("0312-T-K7XM"): se escribe en el sobre del
# dinero para ligarlo con el corte del POS. Los cortes anteriores también
# reciben uno.
class AddCodeToCashCounts < ActiveRecord::Migration[8.1]
  ALPHABET = "ACDEFHJKMNPRTUVWXY34679".chars.freeze

  def up
    add_column :cash_counts, :code, :string
    used = []
    select_rows("SELECT id, created_at, shift FROM cash_counts ORDER BY id").each do |id, created_at, shift|
      time = Time.find_zone("UTC").parse(created_at.to_s).in_time_zone
      code = nil
      loop do
        code = "#{time.strftime('%d%m')}-#{shift == 'manana' ? 'M' : 'T'}-#{Array.new(4) { ALPHABET.sample }.join}"
        break unless used.include?(code)
      end
      used << code
      execute "UPDATE cash_counts SET code = #{quote(code)} WHERE id = #{id}"
    end
    add_index :cash_counts, :code, unique: true
  end

  def down
    remove_index :cash_counts, :code
    remove_column :cash_counts, :code
  end
end
