package com.ndevstudio.expensetracker.dto;

import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.util.ArrayList;
import java.util.List;

@Data
@NoArgsConstructor
@AllArgsConstructor
public class MigrationResponse {
    private boolean success = true;
    private List<MigratedItemResult> categories = new ArrayList<>();
    private List<MigratedItemResult> books = new ArrayList<>();
    private List<MigratedItemResult> expenses = new ArrayList<>();
    private List<MigratedItemResult> investments = new ArrayList<>();
    private List<MigrationConflict> conflicts = new ArrayList<>();

    @Data
    @NoArgsConstructor
    @AllArgsConstructor
    public static class MigratedItemResult {
        private String clientId;
        private Long serverId;
        private String status; // CREATED | ALREADY_EXISTS | LINKED_EXISTING
    }

    @Data
    @NoArgsConstructor
    @AllArgsConstructor
    public static class MigrationConflict {
        private String entityType;
        private String clientId;
        private Long existingServerId;
        private String reason;
    }
}
