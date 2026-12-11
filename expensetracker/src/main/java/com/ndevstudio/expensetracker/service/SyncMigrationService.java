package com.ndevstudio.expensetracker.service;

import com.ndevstudio.expensetracker.dto.MigrationRequest;
import com.ndevstudio.expensetracker.dto.MigrationResponse;
import com.ndevstudio.expensetracker.dto.MigrationResponse.MigratedItemResult;
import com.ndevstudio.expensetracker.dto.MigrationResponse.MigrationConflict;
import com.ndevstudio.expensetracker.entity.Book;
import com.ndevstudio.expensetracker.entity.Category;
import com.ndevstudio.expensetracker.entity.Expense;
import com.ndevstudio.expensetracker.entity.Investment;
import com.ndevstudio.expensetracker.entity.User;
import com.ndevstudio.expensetracker.repository.BookRepository;
import com.ndevstudio.expensetracker.repository.CategoryRepository;
import com.ndevstudio.expensetracker.repository.ExpenseRepository;
import com.ndevstudio.expensetracker.repository.InvestmentRepository;
import com.ndevstudio.expensetracker.repository.UserRepository;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.Authentication;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;
import org.springframework.web.server.ResponseStatusException;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeParseException;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;

@Service
public class SyncMigrationService {

    private static final Set<String> RECOGNIZED_DEFAULT_CATEGORY_NAMES = Set.of(
            "food",
            "transportation",
            "shopping",
            "home",
            "utilities",
            "healthcare",
            "travel",
            "education",
            "savings",
            "investment",
            "receipt",
            "other",
            "cash",
            "upi",
            "bank"
    );

    private final UserRepository userRepository;
    private final CategoryRepository categoryRepository;
    private final BookRepository bookRepository;
    private final ExpenseRepository expenseRepository;
    private final InvestmentRepository investmentRepository;

    @Autowired
    public SyncMigrationService(
            UserRepository userRepository,
            CategoryRepository categoryRepository,
            BookRepository bookRepository,
            ExpenseRepository expenseRepository,
            InvestmentRepository investmentRepository
    ) {
        this.userRepository = userRepository;
        this.categoryRepository = categoryRepository;
        this.bookRepository = bookRepository;
        this.expenseRepository = expenseRepository;
        this.investmentRepository = investmentRepository;
    }

    @Transactional(rollbackFor = Exception.class)
    public MigrationResponse migrate(MigrationRequest request, Authentication authentication) {
        if (request == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Migration payload is required");
        }

        User authUser = userRepository.findByEmail(authentication.getName())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Authenticated user not found"));

        if (request.getUserId() != null && !request.getUserId().equals(authUser.getId())) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Cross-account migration is forbidden");
        }

        // Row-level lock per user prevents concurrent migration requests from racing or creating duplicates
        User lockedUser = userRepository.findByIdForUpdate(authUser.getId())
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Authenticated user not found"));

        MigrationResponse response = new MigrationResponse();
        Map<String, Category> resolvedCategories = new HashMap<>();
        Map<String, Book> resolvedBooks = new HashMap<>();

        migrateCategories(request.getCategories(), lockedUser, resolvedCategories, response);
        migrateBooks(request.getBooks(), lockedUser, resolvedBooks, response);
        migrateExpenses(request.getExpenses(), lockedUser, resolvedBooks, resolvedCategories, response);
        migrateInvestments(request.getInvestments(), lockedUser, response);

        response.setSuccess(true);
        return response;
    }

    private void migrateCategories(
            List<MigrationRequest.CategoryMigrationItem> items,
            User user,
            Map<String, Category> resolvedCategories,
            MigrationResponse response
    ) {
        if (items == null || items.isEmpty()) return;

        Map<String, ResolvedCategoryInput> batchSeen = new HashMap<>();
        for (MigrationRequest.CategoryMigrationItem item : items) {
            String clientId = MoneyPrecision.requireClientId(item.getClientId(), "Category");
            String name = requireNonBlank(item.getName(), "Category name is required");
            String icon = StringUtils.hasText(item.getIcon()) ? item.getIcon().trim() : "More";
            String color = StringUtils.hasText(item.getColor()) ? item.getColor().trim() : "#000000";

            if (batchSeen.containsKey(clientId)) {
                Category firstResolved = resolvedCategories.get(clientId);
                ResolvedCategoryInput first = batchSeen.get(clientId);
                String reason = Objects.equals(first.name(), name)
                        && Objects.equals(first.icon(), icon)
                        && Objects.equals(first.color(), color)
                        ? "Duplicate category clientId in migration batch"
                        : "Conflicting duplicate category clientId in migration batch";
                response.getConflicts().add(new MigrationConflict(
                        "CATEGORY",
                        clientId,
                        firstResolved != null ? firstResolved.getId() : null,
                        reason
                ));
                continue;
            }
            batchSeen.put(clientId, new ResolvedCategoryInput(name, icon, color));

            Optional<Category> existingByClientId = categoryRepository.findByUserAndClientId(user, clientId);
            if (existingByClientId.isPresent()) {
                Category existing = existingByClientId.get();
                resolvedCategories.put(clientId, existing);
                response.getCategories().add(new MigratedItemResult(clientId, existing.getId(), "ALREADY_EXISTS"));
                boolean matches = Objects.equals(safeTrim(existing.getName()), name)
                        && Objects.equals(safeTrim(existing.getIcon()), icon)
                        && Objects.equals(safeTrim(existing.getColor()), color);
                if (!matches) {
                    response.getConflicts().add(new MigrationConflict(
                            "CATEGORY",
                            clientId,
                            existing.getId(),
                            "Existing server category preserved; attributes differ from migration payload"
                    ));
                }
                continue;
            }

            // Only explicitly recognized default categories may link to an existing server category by name
            if (Boolean.TRUE.equals(item.getIsDefault()) && isRecognizedDefaultCategory(name, clientId)) {
                Optional<Category> existingDefault = categoryRepository.findFirstByUserAndNameIgnoreCase(user, name);
                if (existingDefault.isPresent()) {
                    Category existing = existingDefault.get();
                    resolvedCategories.put(clientId, existing);
                    response.getCategories().add(new MigratedItemResult(clientId, existing.getId(), "LINKED_EXISTING"));
                    continue;
                }
            }

            Category created = new Category();
            created.setClientId(clientId);
            created.setName(name);
            created.setIcon(icon);
            created.setColor(color);
            created.setUser(user);

            Category saved = categoryRepository.save(created);
            resolvedCategories.put(clientId, saved);
            response.getCategories().add(new MigratedItemResult(clientId, saved.getId(), "CREATED"));
        }
    }

    private void migrateBooks(
            List<MigrationRequest.BookMigrationItem> items,
            User user,
            Map<String, Book> resolvedBooks,
            MigrationResponse response
    ) {
        if (items == null || items.isEmpty()) return;

        Map<String, MigrationRequest.BookMigrationItem> batchSeen = new HashMap<>();
        for (MigrationRequest.BookMigrationItem item : items) {
            String clientId = MoneyPrecision.requireClientId(item.getClientId(), "Book");
            String name = requireNonBlank(item.getName(), "Book name is required");
            String subtitle = item.getSubtitle() != null ? item.getSubtitle().trim() : "";

            if (batchSeen.containsKey(clientId)) {
                Book firstResolved = resolvedBooks.get(clientId);
                MigrationRequest.BookMigrationItem first = batchSeen.get(clientId);
                String reason = Objects.equals(safeTrim(first.getName()), name)
                        && Objects.equals(safeTrim(first.getSubtitle()), subtitle)
                        && first.isArchived() == item.isArchived()
                        ? "Duplicate book clientId in migration batch"
                        : "Conflicting duplicate book clientId in migration batch";
                response.getConflicts().add(new MigrationConflict(
                        "BOOK",
                        clientId,
                        firstResolved != null ? firstResolved.getId() : null,
                        reason
                ));
                continue;
            }
            batchSeen.put(clientId, item);

            Optional<Book> existingOpt = bookRepository.findByUserAndClientId(user, clientId);
            if (existingOpt.isPresent()) {
                Book existing = existingOpt.get();
                resolvedBooks.put(clientId, existing);
                response.getBooks().add(new MigratedItemResult(clientId, existing.getId(), "ALREADY_EXISTS"));
                if (!Objects.equals(safeTrim(existing.getName()), name)
                        || !Objects.equals(safeTrim(existing.getSubtitle()), subtitle)
                        || existing.isArchived() != item.isArchived()) {
                    response.getConflicts().add(new MigrationConflict(
                            "BOOK",
                            clientId,
                            existing.getId(),
                            "Existing server book preserved; attributes differ from migration payload"
                    ));
                }
                continue;
            }

            Book created = new Book();
            created.setClientId(clientId);
            created.setName(name);
            created.setSubtitle(subtitle);
            created.setArchived(item.isArchived());
            created.setUser(user);

            Book saved = bookRepository.save(created);
            resolvedBooks.put(clientId, saved);
            response.getBooks().add(new MigratedItemResult(clientId, saved.getId(), "CREATED"));
        }
    }

    private void migrateExpenses(
            List<MigrationRequest.ExpenseMigrationItem> items,
            User user,
            Map<String, Book> resolvedBooks,
            Map<String, Category> resolvedCategories,
            MigrationResponse response
    ) {
        if (items == null || items.isEmpty()) return;

        Map<String, ResolvedExpenseInput> batchSeen = new HashMap<>();
        Map<String, Expense> batchPersisted = new HashMap<>();

        for (MigrationRequest.ExpenseMigrationItem item : items) {
            String clientId = MoneyPrecision.requireClientId(item.getClientId(), "Expense");
            BigDecimal amount = MoneyPrecision.normalizeStrictNonNegative(item.getAmount());
            LocalDateTime parsedDate = parseExpenseDate(item.getDate(), clientId);
            String description = item.getDescription() != null ? item.getDescription().trim() : "";

            // Resolve parent Book (must exist in batch or be owned by authenticated user)
            Book targetBook = resolveBookReference(item, user, resolvedBooks, clientId);
            Category targetCategory = resolveCategoryReference(item, user, resolvedCategories, clientId);
            Long targetBookId = targetBook != null ? targetBook.getId() : null;
            Long targetCategoryId = targetCategory != null ? targetCategory.getId() : null;

            if (batchSeen.containsKey(clientId)) {
                Expense firstSaved = batchPersisted.get(clientId);
                ResolvedExpenseInput first = batchSeen.get(clientId);
                boolean identical = first.amount().compareTo(amount) == 0
                        && first.credit() == item.isCredit()
                        && Objects.equals(first.description(), description)
                        && Objects.equals(first.date(), parsedDate)
                        && Objects.equals(first.bookId(), targetBookId)
                        && Objects.equals(first.categoryId(), targetCategoryId);
                response.getConflicts().add(new MigrationConflict(
                        "EXPENSE",
                        clientId,
                        firstSaved != null ? firstSaved.getId() : null,
                        identical
                                ? "Duplicate expense clientId in migration batch"
                                : "Conflicting duplicate expense clientId in migration batch"
                ));
                continue;
            }
            batchSeen.put(clientId, new ResolvedExpenseInput(
                    amount, item.isCredit(), description, parsedDate, targetBookId, targetCategoryId
            ));

            Optional<Expense> existingOpt = expenseRepository.findByUserAndClientId(user, clientId);
            if (existingOpt.isPresent()) {
                Expense existing = existingOpt.get();
                batchPersisted.put(clientId, existing);
                response.getExpenses().add(new MigratedItemResult(clientId, existing.getId(), "ALREADY_EXISTS"));
                Long existingBookId = existing.getBook() != null ? existing.getBook().getId() : null;
                Long existingCategoryId = existing.getCategory() != null ? existing.getCategory().getId() : null;
                boolean matches = existing.getAmount() != null
                        && existing.getAmount().compareTo(amount) == 0
                        && existing.isCredit() == item.isCredit()
                        && Objects.equals(safeTrim(existing.getDescription()), description)
                        && Objects.equals(existing.getDate(), parsedDate)
                        && Objects.equals(existingBookId, targetBookId)
                        && Objects.equals(existingCategoryId, targetCategoryId);
                if (!matches) {
                    response.getConflicts().add(new MigrationConflict(
                            "EXPENSE",
                            clientId,
                            existing.getId(),
                            "Existing server expense preserved; values differ from migration payload"
                    ));
                }
                continue;
            }

            Expense created = new Expense();
            created.setClientId(clientId);
            created.setDescription(description);
            created.setAmount(amount);
            created.setCredit(item.isCredit());
            created.setDate(parsedDate);
            created.setBook(targetBook);
            created.setCategory(targetCategory);
            created.setUser(user);

            Expense saved = expenseRepository.save(created);
            batchPersisted.put(clientId, saved);
            response.getExpenses().add(new MigratedItemResult(clientId, saved.getId(), "CREATED"));
        }
    }

    private void migrateInvestments(
            List<MigrationRequest.InvestmentMigrationItem> items,
            User user,
            MigrationResponse response
    ) {
        if (items == null || items.isEmpty()) return;

        Map<String, MigrationRequest.InvestmentMigrationItem> batchSeen = new HashMap<>();
        Map<String, Investment> batchPersisted = new HashMap<>();

        for (MigrationRequest.InvestmentMigrationItem item : items) {
            String clientId = MoneyPrecision.requireClientId(item.getClientId(), "Investment");
            String description = requireNonBlank(item.getDescription(), "Investment description is required");
            BigDecimal amount = MoneyPrecision.normalizeStrictNonNegative(item.getAmount());

            if (batchSeen.containsKey(clientId)) {
                Investment firstSaved = batchPersisted.get(clientId);
                MigrationRequest.InvestmentMigrationItem first = batchSeen.get(clientId);
                BigDecimal firstAmount = MoneyPrecision.normalizeStrictNonNegative(first.getAmount());
                boolean identical = firstAmount.compareTo(amount) == 0
                        && Objects.equals(safeTrim(first.getDescription()), description);
                response.getConflicts().add(new MigrationConflict(
                        "INVESTMENT",
                        clientId,
                        firstSaved != null ? firstSaved.getId() : null,
                        identical
                                ? "Duplicate investment clientId in migration batch"
                                : "Conflicting duplicate investment clientId in migration batch"
                ));
                continue;
            }
            batchSeen.put(clientId, item);

            Optional<Investment> existingOpt = investmentRepository.findByUserAndClientId(user, clientId);
            if (existingOpt.isPresent()) {
                Investment existing = existingOpt.get();
                batchPersisted.put(clientId, existing);
                response.getInvestments().add(new MigratedItemResult(clientId, existing.getId(), "ALREADY_EXISTS"));
                boolean matches = existing.getAmount() != null
                        && existing.getAmount().compareTo(amount) == 0
                        && Objects.equals(safeTrim(existing.getDescription()), description);
                if (!matches) {
                    response.getConflicts().add(new MigrationConflict(
                            "INVESTMENT",
                            clientId,
                            existing.getId(),
                            "Existing server investment preserved; values differ from migration payload"
                    ));
                }
                continue;
            }

            Investment created = new Investment();
            created.setClientId(clientId);
            created.setDescription(description);
            created.setAmount(amount);
            created.setUser(user);

            Investment saved = investmentRepository.save(created);
            batchPersisted.put(clientId, saved);
            response.getInvestments().add(new MigratedItemResult(clientId, saved.getId(), "CREATED"));
        }
    }

    private Book resolveBookReference(
            MigrationRequest.ExpenseMigrationItem item,
            User user,
            Map<String, Book> resolvedBooks,
            String expenseClientId
    ) {
        String bookClientId = MoneyPrecision.normalizeOptionalClientId(item.getBookClientId());
        Long bookServerId = item.getBookServerId();

        Book byClient = null;
        if (bookClientId != null) {
            byClient = resolvedBooks.get(bookClientId);
            if (byClient == null) {
                byClient = bookRepository.findByUserAndClientId(user, bookClientId).orElse(null);
            }
            if (byClient == null) {
                throw new IllegalArgumentException(
                        "Expense " + expenseClientId + " references unknown bookClientId: " + bookClientId
                );
            }
        }

        Book byServer = null;
        if (bookServerId != null) {
            byServer = bookRepository.findByIdAndUser(bookServerId, user).orElse(null);
            if (byServer == null) {
                throw new IllegalArgumentException(
                        "Expense " + expenseClientId + " references invalid or unauthorized bookServerId: " + bookServerId
                );
            }
        }

        if (byClient != null && byServer != null && !Objects.equals(byClient.getId(), byServer.getId())) {
            throw new IllegalArgumentException(
                    "Expense " + expenseClientId + " has conflicting bookClientId and bookServerId references"
            );
        }

        Book resolved = byClient != null ? byClient : byServer;
        if (resolved == null) {
            throw new IllegalArgumentException("Expense " + expenseClientId + " must reference a valid book");
        }
        return resolved;
    }

    private Category resolveCategoryReference(
            MigrationRequest.ExpenseMigrationItem item,
            User user,
            Map<String, Category> resolvedCategories,
            String expenseClientId
    ) {
        String catClientId = MoneyPrecision.normalizeOptionalClientId(item.getCategoryClientId());
        Long catServerId = item.getCategoryServerId();

        if (catClientId == null && catServerId == null) {
            return null;
        }

        Category byClient = null;
        if (catClientId != null) {
            byClient = resolvedCategories.get(catClientId);
            if (byClient == null) {
                byClient = categoryRepository.findByUserAndClientId(user, catClientId).orElse(null);
            }
            if (byClient == null) {
                throw new IllegalArgumentException(
                        "Expense " + expenseClientId + " references unknown categoryClientId: " + catClientId
                );
            }
        }

        Category byServer = null;
        if (catServerId != null) {
            byServer = categoryRepository.findByIdAndUser(catServerId, user).orElse(null);
            if (byServer == null) {
                throw new IllegalArgumentException(
                        "Expense " + expenseClientId + " references invalid or unauthorized categoryServerId: " + catServerId
                );
            }
        }

        if (byClient != null && byServer != null && !Objects.equals(byClient.getId(), byServer.getId())) {
            throw new IllegalArgumentException(
                    "Expense " + expenseClientId + " has conflicting categoryClientId and categoryServerId references"
            );
        }

        return byClient != null ? byClient : byServer;
    }

    private static boolean isRecognizedDefaultCategory(String name, String clientId) {
        String lower = name.trim().toLowerCase();
        return RECOGNIZED_DEFAULT_CATEGORY_NAMES.contains(lower)
                && clientId.equals("default-" + lower.replaceAll("\\s+", "_"));
    }

    private static String requireNonBlank(String value, String message) {
        if (!StringUtils.hasText(value)) {
            throw new IllegalArgumentException(message);
        }
        return value.trim();
    }

    private static LocalDateTime parseExpenseDate(String rawDate, String clientId) {
        if (!StringUtils.hasText(rawDate)) {
            throw new IllegalArgumentException("Expense date is required for clientId: " + clientId);
        }
        String trimmed = rawDate.trim();
        try {
            return OffsetDateTime.parse(trimmed)
                    .withOffsetSameInstant(ZoneOffset.UTC)
                    .toLocalDateTime();
        } catch (DateTimeParseException ignored) {
            try {
                return LocalDateTime.parse(trimmed);
            } catch (DateTimeParseException ex) {
                throw new IllegalArgumentException(
                        "Invalid ISO-8601 expense date for clientId " + clientId + ": " + trimmed
                );
            }
        }
    }

    private static String safeTrim(String value) {
        return value == null ? "" : value.trim();
    }

    private record ResolvedCategoryInput(String name, String icon, String color) {
    }

    private record ResolvedExpenseInput(
            BigDecimal amount,
            boolean credit,
            String description,
            LocalDateTime date,
            Long bookId,
            Long categoryId
    ) {
    }
}
