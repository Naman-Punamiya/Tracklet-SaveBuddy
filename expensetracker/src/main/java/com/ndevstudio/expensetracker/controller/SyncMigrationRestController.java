package com.ndevstudio.expensetracker.controller;

import com.ndevstudio.expensetracker.dto.MigrationRequest;
import com.ndevstudio.expensetracker.dto.MigrationResponse;
import com.ndevstudio.expensetracker.service.SyncMigrationService;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

import java.util.Map;

@RestController
@RequestMapping("/api/sync")
public class SyncMigrationRestController {

    private final SyncMigrationService syncMigrationService;

    @Autowired
    public SyncMigrationRestController(SyncMigrationService syncMigrationService) {
        this.syncMigrationService = syncMigrationService;
    }

    @PostMapping("/migrate")
    public ResponseEntity<?> migrateGuestData(
            @RequestBody(required = false) MigrationRequest request,
            Authentication authentication
    ) {
        if (authentication == null
                || !authentication.isAuthenticated()
                || "anonymousUser".equals(authentication.getName())) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED).build();
        }

        try {
            MigrationResponse response = syncMigrationService.migrate(request, authentication);
            return ResponseEntity.ok(response);
        } catch (ResponseStatusException ex) {
            return ResponseEntity.status(ex.getStatusCode())
                    .body(Map.of("error", ex.getReason() != null ? ex.getReason() : "Migration rejected"));
        } catch (IllegalArgumentException ex) {
            return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                    .body(Map.of("error", ex.getMessage()));
        }
    }
}
