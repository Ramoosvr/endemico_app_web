# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_230000) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "agent_messages", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "role", null: false
    t.text "content", default: "", null: false
    t.text "tool_payload"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "created_at"], name: "index_agent_messages_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_agent_messages_on_user_id"
  end

  create_table "api_tokens", force: :cascade do |t|
    t.string "name", null: false
    t.string "token_digest", null: false
    t.string "scopes", default: "read,write", null: false
    t.datetime "last_used_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_api_tokens_on_token_digest", unique: true
  end

  create_table "arrival_tickets", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "supplier", null: false
    t.string "note"
    t.boolean "invoice", default: false, null: false
    t.decimal "extra_cost", precision: 10, scale: 2, default: "0.0", null: false
    t.string "extra_note"
    t.integer "supplier_payment_id"
    t.datetime "annulled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "consignment", default: false, null: false
    t.boolean "opening_balance", default: false, null: false
    t.index ["supplier_payment_id"], name: "index_arrival_tickets_on_supplier_payment_id"
    t.index ["user_id"], name: "index_arrival_tickets_on_user_id"
  end

  create_table "attendance_punches", force: :cascade do |t|
    t.integer "barista_id", null: false
    t.integer "barista_passkey_id"
    t.string "kind", null: false
    t.string "shift", null: false
    t.date "day", null: false
    t.datetime "punched_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barista_id"], name: "index_attendance_punches_on_barista_id"
    t.index ["barista_passkey_id"], name: "index_attendance_punches_on_barista_passkey_id"
    t.index ["day", "barista_id"], name: "index_attendance_punches_on_day_and_barista_id"
  end

  create_table "barista_passkeys", force: :cascade do |t|
    t.integer "barista_id", null: false
    t.string "external_id", null: false
    t.text "public_key", null: false
    t.bigint "sign_count", default: 0, null: false
    t.string "device_label"
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barista_id"], name: "index_barista_passkeys_on_barista_id"
    t.index ["external_id"], name: "index_barista_passkeys_on_external_id", unique: true
  end

  create_table "baristas", force: :cascade do |t|
    t.string "name", null: false
    t.boolean "active", default: true, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "webauthn_id"
    t.string "rest_days", default: "", null: false
    t.string "slack_user_id"
    t.index ["name"], name: "index_baristas_on_name", unique: true
    t.index ["webauthn_id"], name: "index_baristas_on_webauthn_id", unique: true
  end

  create_table "cash_counts", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "kind", null: false
    t.integer "d1", default: 0, null: false
    t.integer "d2", default: 0, null: false
    t.integer "d5", default: 0, null: false
    t.integer "d10", default: 0, null: false
    t.integer "d20", default: 0, null: false
    t.integer "d50", default: 0, null: false
    t.integer "d100", default: 0, null: false
    t.integer "d200", default: 0, null: false
    t.integer "d500", default: 0, null: false
    t.decimal "total", precision: 10, scale: 2, default: "0.0", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "shift"
    t.decimal "sold_cash", precision: 10, scale: 2, default: "0.0"
    t.decimal "sold_card", precision: 10, scale: 2, default: "0.0"
    t.decimal "sold_usd", precision: 10, scale: 2, default: "0.0"
    t.decimal "sold_transfer", precision: 10, scale: 2, default: "0.0"
    t.integer "usd1", default: 0, null: false
    t.integer "usd5", default: 0, null: false
    t.integer "usd10", default: 0, null: false
    t.integer "usd20", default: 0, null: false
    t.integer "usd50", default: 0, null: false
    t.integer "usd100", default: 0, null: false
    t.decimal "total_usd", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "cash_fondo", precision: 10, scale: 2
    t.decimal "cash_sobre", precision: 10, scale: 2
    t.decimal "cash_supplier_payments", precision: 10, scale: 2
    t.json "stock_counts"
    t.string "code"
    t.decimal "cash_difference", precision: 10, scale: 2
    t.decimal "cash_expected", precision: 10, scale: 2
    t.decimal "usd_expected", precision: 10, scale: 2
    t.decimal "card_expected", precision: 10, scale: 2
    t.decimal "cash_sales", precision: 10, scale: 2
    t.decimal "usd_sobre", precision: 10, scale: 2
    t.json "cash_lines"
    t.datetime "counted_from"
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.string "annul_reason"
    t.decimal "tip_card", precision: 10, scale: 2
    t.decimal "tip_cash", precision: 10, scale: 2
    t.index ["code"], name: "index_cash_counts_on_code", unique: true
    t.index ["kind", "created_at"], name: "index_cash_counts_on_kind_and_created_at"
    t.index ["shift"], name: "index_cash_counts_on_shift"
    t.index ["user_id"], name: "index_cash_counts_on_user_id"
  end

  create_table "cash_deposits", force: :cascade do |t|
    t.integer "user_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "reason"
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.string "annul_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "externo", null: false
    t.index ["annulled_by_user_id"], name: "index_cash_deposits_on_annulled_by_user_id"
    t.index ["user_id"], name: "index_cash_deposits_on_user_id"
  end

  create_table "cash_withdrawals", force: :cascade do |t|
    t.integer "user_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "caja", null: false
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.string "annul_reason"
    t.index ["annulled_by_user_id"], name: "index_cash_withdrawals_on_annulled_by_user_id"
    t.index ["user_id"], name: "index_cash_withdrawals_on_user_id"
  end

  create_table "consignment_cuts", force: :cascade do |t|
    t.string "supplier", null: false
    t.integer "user_id", null: false
    t.integer "supplier_payment_id", null: false
    t.decimal "total", precision: 10, scale: 2, null: false
    t.json "lines", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["supplier_payment_id"], name: "index_consignment_cuts_on_supplier_payment_id", unique: true
    t.index ["user_id"], name: "index_consignment_cuts_on_user_id"
  end

  create_table "cost_lot_draws", force: :cascade do |t|
    t.integer "cost_lot_id", null: false
    t.integer "inventory_movement_id", null: false
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.decimal "unit_cost", precision: 16, scale: 6, null: false
    t.datetime "created_at", null: false
    t.index ["cost_lot_id"], name: "index_cost_lot_draws_on_cost_lot_id"
    t.index ["inventory_movement_id"], name: "index_cost_lot_draws_on_inventory_movement_id"
  end

  create_table "cost_lots", force: :cascade do |t|
    t.integer "ingredient_id", null: false
    t.integer "inventory_movement_id"
    t.string "origin", null: false
    t.string "supplier"
    t.datetime "received_at", null: false
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.decimal "remaining", precision: 12, scale: 3, null: false
    t.decimal "unit_cost", precision: 16, scale: 6, default: "0.0", null: false
    t.date "expires_on"
    t.datetime "exhausted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ingredient_id", "received_at", "id"], name: "index_cost_lots_on_ingredient_id_and_received_at_and_id"
    t.index ["ingredient_id"], name: "index_cost_lots_on_ingredient_id"
    t.index ["inventory_movement_id"], name: "index_cost_lots_on_inventory_movement_id"
  end

  create_table "drink_test_lines", force: :cascade do |t|
    t.integer "drink_test_id", null: false
    t.integer "ingredient_id"
    t.string "name", null: false
    t.decimal "entered_amount", precision: 12, scale: 3, null: false
    t.string "entered_unit", null: false
    t.decimal "amount", precision: 12, scale: 3
    t.decimal "cost", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["drink_test_id"], name: "index_drink_test_lines_on_drink_test_id"
    t.index ["ingredient_id"], name: "index_drink_test_lines_on_ingredient_id"
  end

  create_table "drink_tests", force: :cascade do |t|
    t.string "name", null: false
    t.string "note"
    t.integer "user_id", null: false
    t.decimal "cost", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "annulled_at"
    t.integer "annulled_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["annulled_by_id"], name: "index_drink_tests_on_annulled_by_id"
    t.index ["created_at"], name: "index_drink_tests_on_created_at"
    t.index ["user_id"], name: "index_drink_tests_on_user_id"
  end

  create_table "envelope_draws", force: :cascade do |t|
    t.integer "cash_count_id", null: false
    t.string "drawable_type", null: false
    t.integer "drawable_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.datetime "released_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "usd_amount", precision: 10, scale: 2, default: "0.0", null: false
    t.index ["cash_count_id"], name: "index_envelope_draws_on_cash_count_id"
    t.index ["drawable_type", "drawable_id"], name: "index_envelope_draws_on_drawable"
  end

  create_table "ingredients", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "unit", default: "pza", null: false
    t.decimal "stock", precision: 12, scale: 3, default: "0.0", null: false
    t.decimal "min_stock", precision: 12, scale: 3, default: "0.0", null: false
    t.decimal "cost_per_unit", precision: 10, scale: 2, default: "0.0", null: false
    t.string "supplier"
    t.string "external_id"
    t.string "category", default: "otros", null: false
    t.string "section"
    t.integer "section_position", default: 0, null: false
    t.integer "position", default: 0, null: false
    t.string "brand"
    t.decimal "package_size", precision: 12, scale: 3
    t.string "package_unit"
    t.decimal "package_count", precision: 12, scale: 3
    t.decimal "package_price", precision: 10, scale: 2
    t.datetime "archived_at"
    t.decimal "unit_cost", precision: 16, scale: 6
    t.decimal "initial_stock", precision: 12, scale: 3, default: "0.0", null: false
    t.boolean "created_in_pos", default: false, null: false
    t.datetime "matriz_seen_at"
    t.text "preparation_steps"
    t.integer "renew_every_days"
    t.boolean "daily_count", default: false, null: false
    t.integer "daily_count_position", default: 0, null: false
    t.string "count_mode"
    t.decimal "count_unit_size", precision: 12, scale: 3
    t.decimal "count_tolerance", precision: 12, scale: 3
    t.boolean "tracks_expiry"
    t.integer "alternate_of_id"
    t.decimal "pending_package_price", precision: 10, scale: 2
    t.datetime "pending_price_at"
    t.boolean "urgent", default: false, null: false
    t.index "LOWER(name)", name: "index_ingredients_on_lower_name", unique: true
    t.index ["alternate_of_id"], name: "index_ingredients_on_alternate_of_id"
    t.index ["category"], name: "index_ingredients_on_category"
    t.index ["external_id"], name: "index_ingredients_on_external_id", unique: true
  end

  create_table "inventory_movements", force: :cascade do |t|
    t.integer "ingredient_id", null: false
    t.integer "order_id"
    t.integer "order_item_id"
    t.integer "user_id"
    t.string "kind", null: false
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.decimal "stock_after", precision: 12, scale: 3
    t.string "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "unit_cost", precision: 16, scale: 6
    t.integer "arrival_ticket_id"
    t.decimal "cost", precision: 10, scale: 2
    t.string "supplier"
    t.integer "supplier_payment_id"
    t.string "price_review"
    t.datetime "price_reviewed_at"
    t.integer "price_reviewed_by_id"
    t.date "expires_on"
    t.datetime "expiry_handled_at"
    t.integer "expiry_handled_by_id"
    t.string "expiry_outcome"
    t.integer "drink_test_id"
    t.decimal "consignment_settled_qty", precision: 12, scale: 3, default: "0.0", null: false
    t.index ["arrival_ticket_id"], name: "index_inventory_movements_on_arrival_ticket_id"
    t.index ["drink_test_id"], name: "index_inventory_movements_on_drink_test_id"
    t.index ["expires_on"], name: "index_inventory_movements_on_expires_on"
    t.index ["ingredient_id"], name: "index_inventory_movements_on_ingredient_id"
    t.index ["kind", "created_at"], name: "index_inventory_movements_on_kind_and_created_at"
    t.index ["order_id"], name: "index_inventory_movements_on_order_id"
    t.index ["order_item_id"], name: "index_inventory_movements_on_order_item_id"
    t.index ["supplier_payment_id"], name: "index_inventory_movements_on_supplier_payment_id"
    t.index ["user_id"], name: "index_inventory_movements_on_user_id"
  end

  create_table "merma_corrections", force: :cascade do |t|
    t.integer "ingredient_id", null: false
    t.date "day", null: false
    t.decimal "value", precision: 12, scale: 2, null: false
    t.string "note", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "verdict", default: "real", null: false
    t.decimal "amount", precision: 12, scale: 3
    t.index ["day"], name: "index_merma_corrections_on_day"
    t.index ["ingredient_id"], name: "index_merma_corrections_on_ingredient_id"
  end

  create_table "mermas", force: :cascade do |t|
    t.integer "ingredient_id", null: false
    t.integer "user_id", null: false
    t.decimal "amount", precision: 12, scale: 3, null: false
    t.text "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "value", precision: 12, scale: 2
    t.string "motive"
    t.string "verdict"
    t.integer "verdict_by_id"
    t.index ["created_at"], name: "index_mermas_on_created_at"
    t.index ["ingredient_id"], name: "index_mermas_on_ingredient_id"
    t.index ["motive"], name: "index_mermas_on_motive"
    t.index ["user_id"], name: "index_mermas_on_user_id"
    t.index ["verdict_by_id"], name: "index_mermas_on_verdict_by_id"
  end

  create_table "money_count_attempts", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "cash_count_id"
    t.string "kind", null: false
    t.string "shift"
    t.string "status", default: "intento", null: false
    t.json "rows", default: [], null: false
    t.text "reason"
    t.string "resolved_by"
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cash_count_id"], name: "index_money_count_attempts_on_cash_count_id"
    t.index ["status", "created_at"], name: "index_money_count_attempts_on_status_and_created_at"
    t.index ["user_id"], name: "index_money_count_attempts_on_user_id"
  end

  create_table "option_choice_ingredients", force: :cascade do |t|
    t.integer "option_choice_id", null: false
    t.integer "ingredient_id", null: false
    t.decimal "quantity_per_unit", precision: 10, scale: 3, default: "1.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ingredient_id"], name: "index_option_choice_ingredients_on_ingredient_id"
    t.index ["option_choice_id", "ingredient_id"], name: "idx_oci_choice_ingredient", unique: true
    t.index ["option_choice_id"], name: "index_option_choice_ingredients_on_option_choice_id"
  end

  create_table "option_choices", force: :cascade do |t|
    t.integer "option_group_id", null: false
    t.string "name", null: false
    t.decimal "extra_price", precision: 10, scale: 2, default: "0.0", null: false
    t.boolean "default_selected", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "external_id"
    t.boolean "available", default: true, null: false
    t.boolean "active", default: true, null: false
    t.integer "ingredient_id"
    t.decimal "fixed_cost", precision: 10, scale: 2
    t.index ["external_id"], name: "index_option_choices_on_external_id", unique: true
    t.index ["ingredient_id"], name: "index_option_choices_on_ingredient_id"
    t.index ["option_group_id"], name: "index_option_choices_on_option_group_id"
  end

  create_table "option_groups", force: :cascade do |t|
    t.integer "product_id", null: false
    t.string "name", null: false
    t.boolean "required", default: true, null: false
    t.string "selection_mode", default: "single", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "external_id"
    t.boolean "active", default: true, null: false
    t.boolean "preselect_first", default: true, null: false
    t.integer "max_choices"
    t.integer "included_choices", default: 0, null: false
    t.decimal "extra_choice_price", precision: 10, scale: 2, default: "0.0", null: false
    t.boolean "only_in_stock", default: false, null: false
    t.index ["external_id"], name: "index_option_groups_on_external_id", unique: true
    t.index ["product_id"], name: "index_option_groups_on_product_id"
  end

  create_table "order_item_extras", force: :cascade do |t|
    t.integer "order_item_id", null: false
    t.integer "ingredient_id", null: false
    t.string "ingredient_name", null: false
    t.decimal "extra_price", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ingredient_id"], name: "index_order_item_extras_on_ingredient_id"
    t.index ["order_item_id", "ingredient_id"], name: "index_oi_extras_on_item_and_ingredient", unique: true
    t.index ["order_item_id"], name: "index_order_item_extras_on_order_item_id"
  end

  create_table "order_item_option_choices", force: :cascade do |t|
    t.integer "order_item_id", null: false
    t.integer "option_choice_id", null: false
    t.string "option_group_name", null: false
    t.string "choice_name", null: false
    t.decimal "extra_price", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "quantity", default: 1, null: false
    t.index ["option_choice_id"], name: "index_order_item_option_choices_on_option_choice_id"
    t.index ["order_item_id", "option_choice_id"], name: "index_oi_choices_on_item_and_choice", unique: true
    t.index ["order_item_id"], name: "index_order_item_option_choices_on_order_item_id"
  end

  create_table "order_item_removed_ingredients", force: :cascade do |t|
    t.integer "order_item_id", null: false
    t.integer "ingredient_id", null: false
    t.string "ingredient_name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ingredient_id"], name: "index_order_item_removed_ingredients_on_ingredient_id"
    t.index ["order_item_id", "ingredient_id"], name: "index_oi_removed_on_item_and_ingredient", unique: true
    t.index ["order_item_id"], name: "index_order_item_removed_ingredients_on_order_item_id"
  end

  create_table "order_items", force: :cascade do |t|
    t.integer "order_id", null: false
    t.integer "product_id", null: false
    t.integer "quantity", default: 1, null: false
    t.decimal "unit_price", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "modifiers_price", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "line_total", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "notes"
    t.string "inventory_status"
    t.string "reward"
    t.boolean "staff_courtesy", default: false, null: false
    t.bigint "app_item_id"
    t.decimal "promo_discount", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "discount_percent", precision: 5, scale: 2, default: "0.0", null: false
    t.datetime "sent_at"
    t.datetime "prepared_at"
    t.index ["order_id"], name: "index_order_items_on_order_id"
    t.index ["product_id"], name: "index_order_items_on_product_id"
  end

  create_table "orders", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "status", default: "open", null: false
    t.decimal "total", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "payment_method"
    t.string "clip_request_id"
    t.string "clip_status"
    t.datetime "clip_last_checked_at"
    t.decimal "usd_received", precision: 10, scale: 2
    t.decimal "usd_rate", precision: 8, scale: 4
    t.string "customer_name"
    t.decimal "cash_received", precision: 10, scale: 2
    t.datetime "prepared_at"
    t.datetime "refunded_at"
    t.text "refund_reason"
    t.integer "refunded_by_user_id"
    t.boolean "refund_prepared"
    t.string "payment_method_original"
    t.datetime "payment_method_changed_at"
    t.integer "payment_method_changed_by_user_id"
    t.json "payment_splits"
    t.boolean "staff", default: false, null: false
    t.string "source", default: "pos", null: false
    t.string "app_order_id"
    t.integer "app_order_number"
    t.string "app_service_mode"
    t.string "app_status"
    t.string "app_status_pending"
    t.decimal "app_price_diff", precision: 10, scale: 2
    t.datetime "app_ready_at"
    t.string "loyalty_code"
    t.string "loyalty_name"
    t.boolean "loyalty_by_qr", default: false, null: false
    t.json "loyalty_snapshot"
    t.string "loyalty_status"
    t.integer "barista_id"
    t.json "app_swap"
    t.datetime "app_swap_deadline"
    t.string "app_customer_language"
    t.datetime "app_preparing_at"
    t.string "promo"
    t.boolean "tab", default: false, null: false
    t.string "service_mode"
    t.datetime "invoiced_at"
    t.index ["app_order_id"], name: "index_orders_on_app_order_id", unique: true
    t.index ["barista_id"], name: "index_orders_on_barista_id"
    t.index ["clip_request_id"], name: "index_orders_on_clip_request_id"
    t.index ["invoiced_at"], name: "index_orders_on_invoiced_at"
    t.index ["loyalty_status"], name: "index_orders_on_loyalty_status"
    t.index ["prepared_at"], name: "index_orders_on_prepared_at"
    t.index ["promo"], name: "index_orders_on_promo"
    t.index ["refunded_at"], name: "index_orders_on_refunded_at"
    t.index ["refunded_by_user_id"], name: "index_orders_on_refunded_by_user_id"
    t.index ["source", "app_status"], name: "index_orders_on_source_and_app_status"
    t.index ["status"], name: "index_orders_on_status"
    t.index ["user_id"], name: "index_orders_on_user_id"
  end

  create_table "preparation_lines", force: :cascade do |t|
    t.integer "output_ingredient_id", null: false
    t.integer "ingredient_id", null: false
    t.decimal "quantity_per_gram", precision: 14, scale: 6, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["output_ingredient_id"], name: "index_preparation_lines_on_output_ingredient_id"
  end

  create_table "prepared_wastes", force: :cascade do |t|
    t.integer "product_id", null: false
    t.integer "user_id", null: false
    t.integer "quantity", null: false
    t.decimal "value", precision: 12, scale: 2
    t.text "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_prepared_wastes_on_created_at"
    t.index ["product_id"], name: "index_prepared_wastes_on_product_id"
    t.index ["user_id"], name: "index_prepared_wastes_on_user_id"
  end

  create_table "process_checks", force: :cascade do |t|
    t.date "day", null: false
    t.integer "process_task_id", null: false
    t.datetime "done_at"
    t.text "note"
    t.integer "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["day", "process_task_id"], name: "index_process_checks_on_day_and_process_task_id", unique: true
    t.index ["process_task_id"], name: "index_process_checks_on_process_task_id"
    t.index ["user_id"], name: "index_process_checks_on_user_id"
  end

  create_table "process_tasks", force: :cascade do |t|
    t.string "checklist", null: false
    t.string "title", null: false
    t.integer "position", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["checklist", "position"], name: "index_process_tasks_on_checklist_and_position"
  end

  create_table "product_ingredients", force: :cascade do |t|
    t.integer "product_id", null: false
    t.integer "ingredient_id", null: false
    t.boolean "default_included", default: true, null: false
    t.decimal "extra_price", precision: 10, scale: 2, default: "0.0", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "quantity_per_unit", precision: 10, scale: 3, default: "0.0", null: false
    t.index ["ingredient_id"], name: "index_product_ingredients_on_ingredient_id"
    t.index ["product_id", "ingredient_id"], name: "index_product_ingredients_on_product_id_and_ingredient_id", unique: true
    t.index ["product_id"], name: "index_product_ingredients_on_product_id"
  end

  create_table "productions", force: :cascade do |t|
    t.integer "product_id"
    t.integer "user_id", null: false
    t.integer "quantity"
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "sandwich", null: false
    t.integer "output_ingredient_id"
    t.decimal "grams", precision: 12, scale: 3
    t.decimal "leftover_grams", precision: 12, scale: 3
    t.integer "bread_choice_id"
    t.json "extra_choice_ids"
    t.boolean "leftover_kept", default: false, null: false
    t.index ["created_at"], name: "index_productions_on_created_at"
    t.index ["product_id"], name: "index_productions_on_product_id"
    t.index ["user_id"], name: "index_productions_on_user_id"
  end

  create_table "products", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind", null: false
    t.decimal "cost", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "price", precision: 10, scale: 2, default: "0.0", null: false
    t.integer "stock", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "subkind"
    t.boolean "featured", default: true, null: false
    t.string "external_id"
    t.boolean "active", default: true, null: false
    t.decimal "fixed_cost", precision: 10, scale: 2
    t.boolean "batch_production", default: false, null: false
    t.index ["external_id"], name: "index_products_on_external_id", unique: true
    t.index ["featured"], name: "index_products_on_featured"
    t.index ["kind", "subkind"], name: "index_products_on_kind_and_subkind"
    t.index ["kind"], name: "index_products_on_kind"
  end

  create_table "recipe_lines", force: :cascade do |t|
    t.integer "product_id", null: false
    t.integer "ingredient_id", null: false
    t.string "size"
    t.string "slot"
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "from_pos", default: false, null: false
    t.index ["ingredient_id"], name: "index_recipe_lines_on_ingredient_id"
    t.index ["product_id"], name: "index_recipe_lines_on_product_id"
  end

  create_table "settings", force: :cascade do |t|
    t.string "key"
    t.text "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_settings_on_key", unique: true
  end

  create_table "shift_leads", force: :cascade do |t|
    t.date "day", null: false
    t.string "shift", null: false
    t.integer "barista_id", null: false
    t.integer "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barista_id"], name: "index_shift_leads_on_barista_id"
    t.index ["day", "shift"], name: "index_shift_leads_on_day_and_shift", unique: true
    t.index ["user_id"], name: "index_shift_leads_on_user_id"
  end

  create_table "stock_count_attempts", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "kind", null: false
    t.string "shift"
    t.string "status", default: "intento", null: false
    t.json "rows", default: [], null: false
    t.text "reason"
    t.string "resolved_by"
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["status", "created_at"], name: "index_stock_count_attempts_on_status_and_created_at"
    t.index ["user_id"], name: "index_stock_count_attempts_on_user_id"
  end

  create_table "stock_count_lines", force: :cascade do |t|
    t.integer "stock_count_id", null: false
    t.integer "ingredient_id", null: false
    t.integer "barista_id"
    t.integer "user_id"
    t.decimal "system_qty", precision: 12, scale: 3, null: false
    t.decimal "counted_qty", precision: 12, scale: 3, null: false
    t.boolean "confirmed", default: false, null: false
    t.string "reason"
    t.decimal "value", precision: 12, scale: 2
    t.integer "merma_id"
    t.integer "inventory_movement_id"
    t.datetime "applied_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barista_id"], name: "index_stock_count_lines_on_barista_id"
    t.index ["ingredient_id"], name: "index_stock_count_lines_on_ingredient_id"
    t.index ["inventory_movement_id"], name: "index_stock_count_lines_on_inventory_movement_id"
    t.index ["merma_id"], name: "index_stock_count_lines_on_merma_id"
    t.index ["stock_count_id", "ingredient_id"], name: "index_stock_count_lines_on_stock_count_id_and_ingredient_id", unique: true
    t.index ["stock_count_id"], name: "index_stock_count_lines_on_stock_count_id"
    t.index ["user_id"], name: "index_stock_count_lines_on_user_id"
  end

  create_table "stock_counts", force: :cascade do |t|
    t.date "day", null: false
    t.string "kind", null: false
    t.string "status", default: "abierto", null: false
    t.integer "barista_id"
    t.integer "user_id"
    t.integer "closed_by_id"
    t.datetime "closed_at"
    t.integer "items_total", default: 0, null: false
    t.decimal "merma_value", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barista_id"], name: "index_stock_counts_on_barista_id"
    t.index ["closed_by_id"], name: "index_stock_counts_on_closed_by_id"
    t.index ["day", "kind"], name: "index_stock_counts_on_day_and_kind", unique: true
    t.index ["user_id"], name: "index_stock_counts_on_user_id"
  end

  create_table "supplier_payments", force: :cascade do |t|
    t.integer "user_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "description", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "supplier"
    t.string "paid_with"
    t.date "envelope_week"
    t.string "previous_paid_with"
    t.text "paid_with_note"
    t.datetime "paid_with_changed_at"
    t.integer "paid_with_changed_by_id"
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.text "annul_reason"
    t.decimal "usd_paid", precision: 10, scale: 2
    t.decimal "usd_rate", precision: 8, scale: 4
    t.index ["created_at"], name: "index_supplier_payments_on_created_at"
    t.index ["envelope_week"], name: "index_supplier_payments_on_envelope_week"
    t.index ["supplier"], name: "index_supplier_payments_on_supplier"
    t.index ["user_id"], name: "index_supplier_payments_on_user_id"
  end

  create_table "supplier_refunds", force: :cascade do |t|
    t.integer "supplier_payment_id", null: false
    t.integer "user_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "returned_to", null: false
    t.date "envelope_week"
    t.text "reason", null: false
    t.datetime "annulled_at"
    t.integer "annulled_by_user_id"
    t.text "annul_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_supplier_refunds_on_created_at"
    t.index ["envelope_week"], name: "index_supplier_refunds_on_envelope_week"
    t.index ["supplier_payment_id"], name: "index_supplier_refunds_on_supplier_payment_id"
    t.index ["user_id"], name: "index_supplier_refunds_on_user_id"
  end

  create_table "supplier_returns", force: :cascade do |t|
    t.string "supplier", null: false
    t.integer "ingredient_id", null: false
    t.integer "user_id", null: false
    t.integer "inventory_movement_id"
    t.integer "supplier_payment_id"
    t.integer "quantity", null: false
    t.decimal "value", precision: 10, scale: 2, default: "0.0", null: false
    t.string "handed_to", null: false
    t.string "resolution"
    t.datetime "resolved_at"
    t.integer "resolved_by_id"
    t.datetime "annulled_at"
    t.integer "annulled_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["annulled_by_id"], name: "index_supplier_returns_on_annulled_by_id"
    t.index ["ingredient_id"], name: "index_supplier_returns_on_ingredient_id"
    t.index ["inventory_movement_id"], name: "index_supplier_returns_on_inventory_movement_id"
    t.index ["resolved_by_id"], name: "index_supplier_returns_on_resolved_by_id"
    t.index ["supplier_payment_id"], name: "index_supplier_returns_on_supplier_payment_id"
    t.index ["user_id"], name: "index_supplier_returns_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "name", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "google_refresh_token"
    t.datetime "google_token_expires_at"
    t.string "role", default: "barista", null: false
    t.json "sections", default: [], null: false
    t.index ["name"], name: "index_users_on_name", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "agent_messages", "users"
  add_foreign_key "arrival_tickets", "users"
  add_foreign_key "attendance_punches", "barista_passkeys"
  add_foreign_key "attendance_punches", "baristas"
  add_foreign_key "barista_passkeys", "baristas"
  add_foreign_key "cash_counts", "users"
  add_foreign_key "cash_deposits", "users"
  add_foreign_key "cash_deposits", "users", column: "annulled_by_user_id"
  add_foreign_key "cash_withdrawals", "users"
  add_foreign_key "cash_withdrawals", "users", column: "annulled_by_user_id"
  add_foreign_key "consignment_cuts", "supplier_payments"
  add_foreign_key "consignment_cuts", "users"
  add_foreign_key "cost_lot_draws", "cost_lots"
  add_foreign_key "cost_lot_draws", "inventory_movements"
  add_foreign_key "cost_lots", "ingredients"
  add_foreign_key "cost_lots", "inventory_movements"
  add_foreign_key "drink_test_lines", "drink_tests"
  add_foreign_key "drink_test_lines", "ingredients"
  add_foreign_key "drink_tests", "users"
  add_foreign_key "drink_tests", "users", column: "annulled_by_id"
  add_foreign_key "envelope_draws", "cash_counts"
  add_foreign_key "ingredients", "ingredients", column: "alternate_of_id"
  add_foreign_key "inventory_movements", "ingredients"
  add_foreign_key "inventory_movements", "users", on_delete: :nullify
  add_foreign_key "merma_corrections", "ingredients"
  add_foreign_key "mermas", "ingredients"
  add_foreign_key "mermas", "users"
  add_foreign_key "mermas", "users", column: "verdict_by_id"
  add_foreign_key "money_count_attempts", "cash_counts"
  add_foreign_key "money_count_attempts", "users"
  add_foreign_key "option_choice_ingredients", "ingredients"
  add_foreign_key "option_choice_ingredients", "option_choices"
  add_foreign_key "option_choices", "option_groups"
  add_foreign_key "option_groups", "products"
  add_foreign_key "order_item_extras", "ingredients"
  add_foreign_key "order_item_extras", "order_items"
  add_foreign_key "order_item_option_choices", "option_choices"
  add_foreign_key "order_item_option_choices", "order_items"
  add_foreign_key "order_item_removed_ingredients", "ingredients"
  add_foreign_key "order_item_removed_ingredients", "order_items"
  add_foreign_key "order_items", "orders"
  add_foreign_key "order_items", "products"
  add_foreign_key "orders", "baristas"
  add_foreign_key "orders", "users"
  add_foreign_key "orders", "users", column: "refunded_by_user_id"
  add_foreign_key "preparation_lines", "ingredients"
  add_foreign_key "preparation_lines", "ingredients", column: "output_ingredient_id"
  add_foreign_key "prepared_wastes", "products"
  add_foreign_key "prepared_wastes", "users"
  add_foreign_key "process_checks", "process_tasks"
  add_foreign_key "process_checks", "users"
  add_foreign_key "product_ingredients", "ingredients"
  add_foreign_key "product_ingredients", "products"
  add_foreign_key "productions", "products"
  add_foreign_key "productions", "users"
  add_foreign_key "recipe_lines", "ingredients"
  add_foreign_key "recipe_lines", "products"
  add_foreign_key "shift_leads", "baristas"
  add_foreign_key "shift_leads", "users"
  add_foreign_key "stock_count_attempts", "users"
  add_foreign_key "stock_count_lines", "baristas"
  add_foreign_key "stock_count_lines", "ingredients"
  add_foreign_key "stock_count_lines", "inventory_movements"
  add_foreign_key "stock_count_lines", "mermas"
  add_foreign_key "stock_count_lines", "stock_counts"
  add_foreign_key "stock_count_lines", "users"
  add_foreign_key "stock_counts", "baristas"
  add_foreign_key "stock_counts", "users"
  add_foreign_key "stock_counts", "users", column: "closed_by_id"
  add_foreign_key "supplier_payments", "users"
  add_foreign_key "supplier_refunds", "supplier_payments"
  add_foreign_key "supplier_refunds", "users"
  add_foreign_key "supplier_returns", "ingredients"
  add_foreign_key "supplier_returns", "inventory_movements"
  add_foreign_key "supplier_returns", "supplier_payments"
  add_foreign_key "supplier_returns", "users"
  add_foreign_key "supplier_returns", "users", column: "annulled_by_id"
  add_foreign_key "supplier_returns", "users", column: "resolved_by_id"
end
