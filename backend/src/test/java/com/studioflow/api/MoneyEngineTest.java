package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.MoneyEngine;
import java.util.List;
import org.junit.jupiter.api.Test;

/** Same cases as the app's money tests — both engines must agree exactly. */
class MoneyEngineTest {

    @Test
    void discountThenTaxMatchesTheApp() {
        // Subtotal 75000; 10% discount = 7500; taxable 67500; 18% tax = 12150.
        var totals = MoneyEngine.calculate(
                List.of(new MoneyEngine.Line(30000, 2), new MoneyEngine.Line(15000, 1)), 10, 0, 1800);
        assertThat(totals.subtotalMinor()).isEqualTo(75000);
        assertThat(totals.discountMinor()).isEqualTo(7500);
        assertThat(totals.taxMinor()).isEqualTo(12150);
        assertThat(totals.totalMinor()).isEqualTo(79650);
    }

    @Test
    void roundingIsHalfUp() {
        assertThat(MoneyEngine.percentOf(333, 15)).isEqualTo(50);   // 49.95 -> 50
        assertThat(MoneyEngine.basisPointsOf(1, 5000)).isEqualTo(1); // 0.5 -> 1
        assertThat(MoneyEngine.basisPointsOf(1, 4999)).isEqualTo(0);
    }

    @Test
    void discountsNeverMakeATotalNegative() {
        var totals = MoneyEngine.calculate(List.of(new MoneyEngine.Line(10000, 1)), 50, 20000, 1800);
        assertThat(totals.discountMinor()).isEqualTo(10000);
        assertThat(totals.totalMinor()).isZero();
    }

    @Test
    void invalidLinesAreRejected() {
        assertThatThrownBy(() -> MoneyEngine.calculate(List.of(new MoneyEngine.Line(-1, 1)), 0, 0, 0))
                .isInstanceOf(ApiException.class);
        assertThatThrownBy(() -> MoneyEngine.calculate(List.of(new MoneyEngine.Line(100, 0)), 0, 0, 0))
                .isInstanceOf(ApiException.class);
        assertThatThrownBy(() -> MoneyEngine.calculate(List.of(), 0, 0, 0))
                .isInstanceOf(ApiException.class);
    }
}
