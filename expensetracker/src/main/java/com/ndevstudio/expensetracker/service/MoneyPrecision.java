package com.ndevstudio.expensetracker.service;

import org.springframework.util.StringUtils;

import java.math.BigDecimal;
import java.math.RoundingMode;

/**
 * Utility for strict BigDecimal monetary normalization and clientId sanitization.
 */
public final class MoneyPrecision {

    private MoneyPrecision() {
    }

    /**
     * Normalizes an amount strictly to 2 decimal places without silent rounding or truncation.
     * Rejects null, negative values, or non-zero fractional precision beyond 2 decimal places.
     */
    public static BigDecimal normalizeStrictNonNegative(BigDecimal amount) {
        if (amount == null) {
            throw new IllegalArgumentException("Amount is required");
        }
        if (amount.compareTo(BigDecimal.ZERO) < 0) {
            throw new IllegalArgumentException("Amount cannot be negative");
        }
        BigDecimal stripped = amount.stripTrailingZeros();
        if (stripped.scale() > 2) {
            throw new IllegalArgumentException("Amount supports at most 2 decimal places without rounding");
        }
        return amount.setScale(2, RoundingMode.UNNECESSARY);
    }

    /**
     * Strict BigDecimal normalization for backward-compatible REST create/edit endpoints.
     * Null defaults to 0.00 for legacy payload compatibility; negative amounts or non-zero
     * fractional precision beyond 2 decimal places are rejected without silent rounding.
     */
    public static BigDecimal normalizeLegacy(BigDecimal amount) {
        if (amount == null) {
            return BigDecimal.ZERO.setScale(2, RoundingMode.UNNECESSARY);
        }
        return normalizeStrictNonNegative(amount);
    }

    /**
     * Trims clientId and returns null when blank. Rejects IDs exceeding 64 characters.
     */
    public static String normalizeOptionalClientId(String rawClientId) {
        if (!StringUtils.hasText(rawClientId)) {
            return null;
        }
        String trimmed = rawClientId.trim();
        if (trimmed.length() > 64) {
            throw new IllegalArgumentException("clientId must not exceed 64 characters");
        }
        return trimmed;
    }

    /**
     * Requires a non-blank clientId (<= 64 characters) for migration endpoints.
     */
    public static String requireClientId(String rawClientId, String entityName) {
        String normalized = normalizeOptionalClientId(rawClientId);
        if (normalized == null) {
            throw new IllegalArgumentException(entityName + " clientId is required");
        }
        return normalized;
    }
}
