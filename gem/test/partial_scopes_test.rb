# frozen_string_literal: true

require "test_helper"

class PartialScopesTest < Minitest::Test
  include DialsTestSupport

  def setup
    super
    define_standard_dials
    Dials.define do
      dial :discount_bps, default: 0, type: :integer, minimum: 0, maximum: 5_000, partial_scopes: true,
           dimensions: { plan: { enum: %w[basic pro] }, market: { enum: %w[KE NG BD] } }
    end
  end

  def test_partial_override_covers_every_value_of_the_unnamed_dimension
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)

    assert_equal 5_000, Dials.get(:discount_bps, plan: "pro", market: "KE")
    assert_equal 5_000, Dials.get(:discount_bps, plan: "pro", market: "BD")
    assert_equal 0, Dials.get(:discount_bps, plan: "basic", market: "KE")
  end

  def test_full_scope_beats_partial_scope
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)
    Dials.set(:discount_bps, 2_000, scope: { plan: "pro", market: "NG" }, actor: ACTOR)

    assert_equal 2_000, Dials.get(:discount_bps, plan: "pro", market: "NG")
    assert_equal 5_000, Dials.get(:discount_bps, plan: "pro", market: "KE")
  end

  def test_partial_scope_beats_global
    Dials.set(:discount_bps, 100, actor: ACTOR)
    Dials.set(:discount_bps, 5_000, scope: { market: "KE" }, actor: ACTOR)

    assert_equal 5_000, Dials.get(:discount_bps, plan: "basic", market: "KE")
    assert_equal 100, Dials.get(:discount_bps, plan: "basic", market: "NG")
  end

  def test_equally_specific_partials_tie_break_by_declared_dimension_order
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)
    Dials.set(:discount_bps, 1_000, scope: { market: "KE" }, actor: ACTOR)

    assert_equal 5_000, Dials.get(:discount_bps, plan: "pro", market: "KE"),
                 "plan is declared before market, so the plan partial wins"
  end

  def test_clearing_a_partial_returns_its_scopes_to_the_global
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)

    assert Dials.clear(:discount_bps, scope: { plan: "pro" }, actor: ACTOR)
    assert_equal 0, Dials.get(:discount_bps, plan: "pro", market: "KE")
  end

  def test_partial_write_validates_dimension_values
    assert_raises(Dials::InvalidScope) { Dials.set(:discount_bps, 1, scope: { plan: "enterprise" }, actor: ACTOR) }
    assert_raises(Dials::InvalidScope) { Dials.set(:discount_bps, 1, scope: { platform: "ios" }, actor: ACTOR) }
  end

  def test_reads_still_name_every_dimension
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)

    assert_raises(Dials::InvalidScope) { Dials.get(:discount_bps, plan: "pro") }
  end

  def test_partial_write_rejected_without_opt_in
    assert_raises(Dials::InvalidScope) do
      Dials.set(:free_delivery_threshold, 10, scope: { market: "KE" }, actor: ACTOR)
    end
  end

  def test_partial_override_stays_clearable_after_the_dial_drops_the_opt_in
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)
    Dials.registry.reset!
    Dials.define do
      dial :discount_bps, default: 0, type: :integer, minimum: 0, maximum: 5_000,
           dimensions: { plan: { enum: %w[basic pro] }, market: { enum: %w[KE NG BD] } }
    end

    assert Dials.clear(:discount_bps, scope: { plan: "pro" }, actor: ACTOR)
    assert_equal 0, Dials.get(:discount_bps, plan: "pro", market: "KE")
  end

  def test_change_log_records_the_partial_scope
    Dials.set(:discount_bps, 5_000, scope: { plan: "pro" }, actor: ACTOR)

    assert_equal({ plan: "pro" }, Dials.changes(key: :discount_bps).first.scope)
  end
end
