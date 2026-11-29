package com.studioflow.api.common;

import java.util.List;

/**
 * Server copy of the app's money engine (flutter_app/lib/core/money.dart).
 * Same integer minor units, same order of operations, same half-up
 * rounding — so a bill the app computed offline is re-derived to the exact
 * same total here, and any mismatch is rejected.
 */
public final class MoneyEngine {

    public static final long MAX_PRICE = 100_000_000L;
    public static final int MAX_QUANTITY = 999;
    public static final int MAX_LINES = 200;
    public static final long MAX_SUBTOTAL = 1_000_000_000L;

    private MoneyEngine() {
    }

    public record Line(long priceMinor, int quantity) {
    }

    public record Totals(long subtotalMinor, long discountMinor, long taxMinor, long totalMinor) {
    }

    public static long percentOf(long amount, int percent) {
        check(amount >= 0, "amount must not be negative");
        check(percent >= 0 && percent <= 100, "discount percent must be 0-100");
        return (amount * percent + 50) / 100;
    }

    public static long basisPointsOf(long amount, int basisPoints) {
        check(amount >= 0, "amount must not be negative");
        check(basisPoints >= 0 && basisPoints <= 10_000, "tax must be 0-10000 basis points");
        return (amount * basisPoints + 5_000) / 10_000;
    }

    public static void validateLine(long priceMinor, int quantity) {
        check(priceMinor >= 0, "price must not be negative");
        check(priceMinor <= MAX_PRICE, "price exceeds cap");
        check(quantity >= 1, "quantity must be at least 1");
        check(quantity <= MAX_QUANTITY, "quantity exceeds cap");
    }

    public static Totals calculate(List<Line> lines, int discountPercent, long flatDiscountMinor,
                                   int taxBasisPoints) {
        check(!lines.isEmpty(), "a bill needs at least one line");
        check(lines.size() <= MAX_LINES, "too many lines");
        check(flatDiscountMinor >= 0, "flat discount must not be negative");
        long subtotal = 0;
        for (Line line : lines) {
            validateLine(line.priceMinor(), line.quantity());
            subtotal += line.priceMinor() * line.quantity();
            check(subtotal <= MAX_SUBTOTAL, "subtotal exceeds cap");
        }
        long discount = percentOf(subtotal, discountPercent) + flatDiscountMinor;
        if (discount > subtotal) {
            discount = subtotal;
        }
        long taxable = subtotal - discount;
        long tax = basisPointsOf(taxable, taxBasisPoints);
        return new Totals(subtotal, discount, tax, taxable + tax);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw ApiException.unprocessable(message);
        }
    }
}
