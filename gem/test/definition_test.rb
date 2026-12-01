# frozen_string_literal: true

require "test_helper"

class DefinitionTest < Minitest::Test
  include DialsTestSupport

  def build(key = :fee, default = 10, **)
    Dials::Definition.new(key, default: default, type: :integer, **)
  end

  def test_valid_types
    assert_equal :boolean, build(:a, true, type: :boolean).type
    assert_equal :integer, build(:b, 1, type: :integer).type
    assert_equal :float, build(:c, 1.5, type: :float).type
    assert_equal :string, build(:d, "x", type: :string).type
    assert_equal :json, build(:e, { "a" => 1 }, type: :json).type
  end

  def test_partial_scopes_needs_two_dimensions
    assert_raises(Dials::InvalidDefinition) { build(partial_scopes: true) }
    assert_raises(Dials::InvalidDefinition) { build(partial_scopes: true, dimensions: %i[market]) }
    assert build(partial_scopes: true, dimensions: %i[market platform]).partial_scopes?
  end

  def test_partial_scopes_must_be_boolean
    assert_raises(Dials::InvalidDefinition) { build(partial_scopes: "yes", dimensions: %i[market platform]) }
  end

  def test_unknown_type_raises
    assert_raises(Dials::InvalidDefinition) { build(type: :decimal) }
  end

  def test_default_must_satisfy_own_rules
    assert_raises(Dials::InvalidDefinition) { build(:fee, "ten", type: :integer) }
    assert_raises(Dials::InvalidDefinition) { build(:fee, 0, type: :integer, minimum: 1) }
    assert_raises(Dials::InvalidDefinition) { build(:fee, nil, type: :integer) }
  end

  def test_false_is_a_storable_boolean
    definition = build(:kill_switch, true, type: :boolean)
    assert_equal false, definition.validate_value!(false)
  end

  def test_false_is_a_storable_default
    definition = build(:kill_switch, false, type: :boolean)
    assert_equal false, definition.default
  end

  def test_nil_is_never_storable
    definition = build
    error = assert_raises(Dials::InvalidValue) { definition.validate_value!(nil) }
    assert_match(/clear/, error.message)
  end

  def test_type_mismatches_rejected
    assert_raises(Dials::InvalidValue) { build(:a, true, type: :boolean).validate_value!("true") }
    assert_raises(Dials::InvalidValue) { build(:b, 1, type: :integer).validate_value!(1.5) }
    assert_raises(Dials::InvalidValue) { build(:d, "x", type: :string).validate_value!(:x) }
  end

  def test_float_accepts_integers
    assert_equal 3, build(:c, 1.5, type: :float).validate_value!(3)
  end

  def test_float_rejects_types_that_do_not_survive_json
    require "bigdecimal"
    definition = build(:c, 1.5, type: :float)
    assert_raises(Dials::InvalidValue) { definition.validate_value!(BigDecimal("1.25")) }
    assert_raises(Dials::InvalidValue) { definition.validate_value!(Rational(1, 2)) }
    assert_raises(Dials::InvalidValue) { definition.validate_value!(Float::NAN) }
    assert_raises(Dials::InvalidValue) { definition.validate_value!(Float::INFINITY) }
  end

  def test_json_requires_round_trip_fidelity
    definition = build(:e, { "a" => 1 }, type: :json)
    assert_equal({ "a" => 1, "b" => [1, 2] }, definition.validate_value!({ "a" => 1, "b" => [1, 2] }))
    assert_equal false, definition.validate_value!(false)
    # Symbols and Times stringify through JSON.generate — the read would
    # return a different value than the write accepted, so they're rejected.
    assert_raises(Dials::InvalidValue) { definition.validate_value!({ a: 1 }) }
    assert_raises(Dials::InvalidValue) { definition.validate_value!(Time.now) }
    assert_raises(Dials::InvalidValue) { definition.validate_value!([:sym]) }
  end

  def test_cyclic_default_raises_invalid_definition_not_stack_error
    cycle = []
    cycle << cycle
    error = assert_raises(Dials::InvalidDefinition) { build(:j, cycle, type: :json) }
    assert_match(/JSON/, error.message)
    refute cycle.frozen?, "a failing declaration must not have frozen the caller's object"
  end

  def test_defaults_are_deep_frozen
    string_default = build(:s, +"mutable", type: :string).default
    assert string_default.frozen?

    json_default = build(:j, { "a" => [1, 2] }, type: :json).default
    assert json_default.frozen?
    assert json_default["a"].frozen?
    assert_raises(FrozenError) { json_default["a"] << 3 }
  end

  def test_malformed_dimension_specs_raise_instead_of_becoming_open
    # String key: a typo must not silently mean "accepts anything".
    assert_raises(Dials::InvalidDefinition) { build(dimensions: { market: { "enum" => %w[KE NG] } }) }
    # Scalar spec: not a valid enum shape.
    assert_raises(Dials::InvalidDefinition) { build(dimensions: { market: "KE" }) }
    # Unknown option keys.
    assert_raises(Dials::InvalidDefinition) { build(dimensions: { market: { choices: %w[KE] } }) }
    # Deliberately open stays expressible.
    assert_nil build(dimensions: { market: {} }).dimensions.first.enum
    assert_nil build(dimensions: { market: nil }).dimensions.first.enum
  end

  def test_callable_validate_escape_hatch
    definition = build(validate: lambda(&:even?))
    assert_equal 4, definition.validate_value!(4)
    error = assert_raises(Dials::InvalidValue) { definition.validate_value!(3) }
    assert_match(/fails its validate check/, error.message)
  end

  def test_validate_must_be_callable
    assert_raises(Dials::InvalidDefinition) { build(validate: "even") }
  end

  def test_bounds_is_gone_with_a_pointer_to_the_schema_keywords
    error = assert_raises(Dials::InvalidDefinition) { build(bounds: 1..100) }
    assert_match(/JSON Schema keywords/, error.message)
  end

  def test_keys_must_be_callable_identifiers
    assert_raises(Dials::InvalidDefinition) { build(:'bad key') }
    assert_raises(Dials::InvalidDefinition) { build(:'fee-bps') }
    assert_raises(Dials::InvalidDefinition) { build(:'9lives') }
    assert_raises(Dials::InvalidDefinition) { build(:fee?) }
  end

  def test_default_label_from_key
    assert_equal "Merchant fee bps", build(:merchant_fee_bps).label
  end

  def test_dimensions_hash_with_enum
    definition = build(dimensions: { market: { enum: %w[KE NG] } })
    assert definition.dimensions?
    assert_equal [:market], definition.dimension_names
    assert_equal %w[KE NG], definition.dimensions.first.enum
  end

  def test_dimensions_shorthand_array_of_names
    definition = build(dimensions: %i[market platform])
    assert_equal %i[market platform], definition.dimension_names
    assert_nil definition.dimensions.first.enum
  end

  def test_dimensions_shorthand_enum_array
    definition = build(dimensions: { market: %w[KE NG] })
    assert_equal %w[KE NG], definition.dimensions.first.enum
  end

  def test_dimensions_callable_enum_resolved_lazily
    calls = 0
    definition = build(dimensions: { market: { enum: lambda {
      calls += 1
      %w[KE]
    } } })
    assert_equal 0, calls
    assert definition.dimensions.first.valid_value?("KE")
    assert definition.dimensions.first.valid_value?(:KE)
    refute definition.dimensions.first.valid_value?("US")
    assert_equal 1, calls
  end

  def test_duplicate_dimension_raises
    assert_raises(Dials::InvalidDefinition) { build(dimensions: [:market, "market"]) }
  end

  def test_definitions_are_frozen
    assert build.frozen?
  end
end
