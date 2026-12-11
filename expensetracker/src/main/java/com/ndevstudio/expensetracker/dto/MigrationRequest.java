package com.ndevstudio.expensetracker.dto;

import lombok.Data;

import java.math.BigDecimal;
import java.util.List;

@Data
public class MigrationRequest {
    /**
     * Optional userId sent by client; never used as ownership authority.
     * If supplied and different from authenticated principal's user ID, request is rejected.
     */
    private Long userId;

    private List<CategoryMigrationItem> categories;
    private List<BookMigrationItem> books;
    private List<ExpenseMigrationItem> expenses;
    private List<InvestmentMigrationItem> investments;

    @Data
    public static class CategoryMigrationItem {
        private String clientId;
        private String name;
        private String icon;
        private String color;
        private Boolean isDefault;
    }

    @Data
    public static class BookMigrationItem {
        private String clientId;
        private String name;
        private String subtitle;
        private boolean archived;
    }

    @Data
    public static class ExpenseMigrationItem {
        private String clientId;
        private String description;
        private BigDecimal amount;
        private boolean credit;
        /**
         * ISO-8601 timestamp string.
         * <p>
         * Unambiguous wire contract for Flutter migration:
         * <ul>
         *   <li><b>Offset / UTC timestamps</b> (e.g. {@code 2026-12-08T14:00:00Z} or
         *       {@code 2026-12-08T19:30:00+05:30}) are parsed via {@code OffsetDateTime} and
         *       converted consistently to UTC ({@code ZoneOffset.UTC}) {@code LocalDateTime}
         *       before storage.</li>
         *   <li><b>Naive local timestamps</b> without an offset (e.g. {@code 2026-12-08T19:30:00},
         *       matching Flutter's un-offset {@code DateTime.toIso8601String()}) are parsed via
         *       {@code LocalDateTime} and preserved verbatim without applying server-local shifts.</li>
         * </ul>
         */
        private String date;
        private String bookClientId;
        private Long bookServerId;
        private String categoryClientId;
        private Long categoryServerId;
    }

    @Data
    public static class InvestmentMigrationItem {
        private String clientId;
        private String description;
        private BigDecimal amount;
    }
}
