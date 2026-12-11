package com.ndevstudio.expensetracker;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.ndevstudio.expensetracker.entity.Book;
import com.ndevstudio.expensetracker.entity.Category;
import com.ndevstudio.expensetracker.entity.Expense;
import com.ndevstudio.expensetracker.entity.Investment;
import com.ndevstudio.expensetracker.entity.User;
import com.ndevstudio.expensetracker.repository.BookRepository;
import com.ndevstudio.expensetracker.repository.CategoryRepository;
import com.ndevstudio.expensetracker.repository.ExpenseRepository;
import com.ndevstudio.expensetracker.repository.InvestmentRepository;
import com.ndevstudio.expensetracker.repository.PasswordResetTokenRepository;
import com.ndevstudio.expensetracker.repository.UserRepository;
import jakarta.persistence.Table;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.core.io.ClassPathResource;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.io.InputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest
@AutoConfigureMockMvc
public class SyncMigrationIntegrationTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BookRepository bookRepository;

    @Autowired
    private CategoryRepository categoryRepository;

    @Autowired
    private ExpenseRepository expenseRepository;

    @Autowired
    private InvestmentRepository investmentRepository;

    @Autowired
    private PasswordResetTokenRepository passwordResetTokenRepository;

    @Autowired
    private PasswordEncoder passwordEncoder;

    private String basicAuthHeader(String email, String password) {
        return "Basic " + Base64.getEncoder().encodeToString((email + ":" + password).getBytes(StandardCharsets.UTF_8));
    }

    private User createUser(String name, String email, String rawPassword) {
        User u = new User();
        u.setName(name);
        u.setEmail(email);
        u.setPassword(passwordEncoder.encode(rawPassword));
        return userRepository.save(u);
    }

    @BeforeEach
    public void cleanDatabase() {
        passwordResetTokenRepository.deleteAll();
        expenseRepository.deleteAll();
        investmentRepository.deleteAll();
        categoryRepository.deleteAll();
        bookRepository.deleteAll();
        userRepository.deleteAll();
    }

    @Test
    public void testSuccessfulMigrationOfBooksCategoriesExpensesAndInvestments() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        String payload = """
                {
                  "categories": [
                    {"clientId": "default-food", "name": "Food", "icon": "Food", "color": "#000000", "isDefault": true},
                    {"clientId": "cat-custom-1", "name": "Freelance Gear", "icon": "Shopping", "color": "#1E4D38", "isDefault": false}
                  ],
                  "books": [
                    {"clientId": "book-active-1", "name": "Household", "subtitle": "Monthly", "archived": false},
                    {"clientId": "book-arch-1", "name": "2025 Trip", "subtitle": "Completed", "archived": true}
                  ],
                  "expenses": [
                    {
                      "clientId": "exp-1",
                      "description": "Salary",
                      "amount": 1000.10,
                      "credit": true,
                      "date": "2026-12-01T09:00:00",
                      "bookClientId": "book-active-1",
                      "categoryClientId": null
                    },
                    {
                      "clientId": "exp-2",
                      "description": "Lunch",
                      "amount": 123.45,
                      "credit": false,
                      "date": "2026-12-01T13:30:00",
                      "bookClientId": "book-active-1",
                      "categoryClientId": "default-food"
                    },
                    {
                      "clientId": "exp-3",
                      "description": "Trip Hotel Refund",
                      "amount": 499.95,
                      "credit": true,
                      "date": "2026-11-15T18:00:00",
                      "bookClientId": "book-arch-1",
                      "categoryClientId": "cat-custom-1"
                    }
                  ],
                  "investments": [
                    {"clientId": "inv-1", "description": "Index Fund SIP", "amount": 5000.75}
                  ]
                }
                """;

        MvcResult res = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(payload))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode body = objectMapper.readTree(res.getResponse().getContentAsString());
        assertTrue(body.get("success").asBoolean());
        assertEquals(2, body.get("categories").size());
        assertEquals(2, body.get("books").size());
        assertEquals(3, body.get("expenses").size());
        assertEquals(1, body.get("investments").size());
        assertEquals(0, body.get("conflicts").size());

        List<Book> books = bookRepository.findByUser(alice);
        assertEquals(2, books.size());
        Book activeBook = bookRepository.findByUserAndClientId(alice, "book-active-1").orElseThrow();
        Book archivedBook = bookRepository.findByUserAndClientId(alice, "book-arch-1").orElseThrow();
        assertFalse(activeBook.isArchived());
        assertTrue(archivedBook.isArchived());

        List<Expense> expenses = expenseRepository.findByUser(alice);
        assertEquals(3, expenses.size());
        Expense exp2 = expenseRepository.findByUserAndClientId(alice, "exp-2").orElseThrow();
        assertEquals(activeBook.getId(), exp2.getBook().getId());
        assertEquals("Food", exp2.getCategory().getName());
        assertEquals(0, new BigDecimal("123.45").compareTo(exp2.getAmount()));

        Expense exp3 = expenseRepository.findByUserAndClientId(alice, "exp-3").orElseThrow();
        assertEquals(archivedBook.getId(), exp3.getBook().getId());
        assertEquals("Freelance Gear", exp3.getCategory().getName());
        assertTrue(exp3.isCredit());

        Investment inv = investmentRepository.findByUserAndClientId(alice, "inv-1").orElseThrow();
        assertEquals(0, new BigDecimal("5000.75").compareTo(inv.getAmount()));
    }

    @Test
    public void testEmptyMigrationSucceeds() throws Exception {
        createUser("Alice", "alice@example.com", "pass123");

        MvcResult res = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode body = objectMapper.readTree(res.getResponse().getContentAsString());
        assertTrue(body.get("success").asBoolean());
        assertEquals(0, body.get("categories").size());
        assertEquals(0, body.get("books").size());
        assertEquals(0, body.get("expenses").size());
        assertEquals(0, body.get("investments").size());
        assertEquals(0, body.get("conflicts").size());
    }

    @Test
    public void testDuplicateMigrationRequestIsIdempotent() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        String payload = """
                {
                  "categories": [{"clientId": "cat-1", "name": "Travel", "icon": "Travel", "color": "#000000", "isDefault": false}],
                  "books": [{"clientId": "book-1", "name": "Daily", "subtitle": "Cash", "archived": false}],
                  "expenses": [{"clientId": "exp-1", "description": "Bus", "amount": 25.50, "credit": false, "date": "2026-12-01T08:00:00", "bookClientId": "book-1", "categoryClientId": "cat-1"}],
                  "investments": [{"clientId": "inv-1", "description": "Gold", "amount": 1500.00}]
                }
                """;

        MvcResult firstRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(payload))
                .andExpect(status().isOk())
                .andReturn();

        MvcResult secondRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(payload))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode firstJson = objectMapper.readTree(firstRes.getResponse().getContentAsString());
        JsonNode secondJson = objectMapper.readTree(secondRes.getResponse().getContentAsString());

        assertEquals("CREATED", firstJson.get("books").get(0).get("status").asText());
        assertEquals("ALREADY_EXISTS", secondJson.get("books").get(0).get("status").asText());
        assertEquals(
                firstJson.get("books").get(0).get("serverId").asLong(),
                secondJson.get("books").get(0).get("serverId").asLong()
        );
        assertEquals(0, secondJson.get("conflicts").size());

        assertEquals(1, categoryRepository.findByUser(alice).size());
        assertEquals(1, bookRepository.findByUser(alice).size());
        assertEquals(1, expenseRepository.findByUser(alice).size());
        assertEquals(1, investmentRepository.findByUser(alice).size());
    }

    @Test
    public void testInterruptedMigrationFollowedByFullRetryResumesCleanly() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        // Simulate partial prior migration (book-1 + exp-1 persisted, exp-2 not yet persisted)
        String partialPayload = """
                {
                  "books": [{"clientId": "book-1", "name": "Ledger", "subtitle": "Sub", "archived": false}],
                  "expenses": [
                    {"clientId": "exp-1", "description": "First", "amount": 10.00, "credit": false, "date": "2026-12-01T10:00:00", "bookClientId": "book-1"}
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(partialPayload))
                .andExpect(status().isOk());

        // Client retries full payload including exp-2
        String retryPayload = """
                {
                  "books": [{"clientId": "book-1", "name": "Ledger", "subtitle": "Sub", "archived": false}],
                  "expenses": [
                    {"clientId": "exp-1", "description": "First", "amount": 10.00, "credit": false, "date": "2026-12-01T10:00:00", "bookClientId": "book-1"},
                    {"clientId": "exp-2", "description": "Second", "amount": 20.00, "credit": true, "date": "2026-12-01T11:00:00", "bookClientId": "book-1"}
                  ]
                }
                """;

        MvcResult retryRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(retryPayload))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode retryJson = objectMapper.readTree(retryRes.getResponse().getContentAsString());
        assertEquals("ALREADY_EXISTS", retryJson.get("books").get(0).get("status").asText());
        assertEquals("ALREADY_EXISTS", retryJson.get("expenses").get(0).get("status").asText());
        assertEquals("CREATED", retryJson.get("expenses").get(1).get("status").asText());

        assertEquals(1, bookRepository.findByUser(alice).size());
        assertEquals(2, expenseRepository.findByUser(alice).size());
    }

    @Test
    public void testDuplicateClientIdsWithinBatchAndAcrossDifferentUsers() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        User bob = createUser("Bob", "bob@example.com", "pass456");

        // Intra-batch duplicate clientId should insert once and report conflict
        String batchWithDup = """
                {
                  "books": [
                    {"clientId": "shared-uuid", "name": "Book One", "subtitle": "A", "archived": false},
                    {"clientId": "shared-uuid", "name": "Book Conflict", "subtitle": "B", "archived": false}
                  ]
                }
                """;

        MvcResult aliceRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(batchWithDup))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode aliceJson = objectMapper.readTree(aliceRes.getResponse().getContentAsString());
        assertEquals(1, aliceJson.get("books").size());
        assertEquals(1, aliceJson.get("conflicts").size());
        assertEquals("BOOK", aliceJson.get("conflicts").get(0).get("entityType").asText());
        assertEquals(1, bookRepository.findByUser(alice).size());
        assertEquals("Book One", bookRepository.findByUser(alice).get(0).getName());

        // Different user using the same clientId string succeeds independently
        String bobPayload = """
                {
                  "books": [
                    {"clientId": "shared-uuid", "name": "Bob's Own Book", "subtitle": "Bob", "archived": false}
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("bob@example.com", "pass456"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(bobPayload))
                .andExpect(status().isOk());

        assertEquals(1, bookRepository.findByUser(bob).size());
        assertEquals("Bob's Own Book", bookRepository.findByUser(bob).get(0).getName());
    }

    @Test
    public void testInvalidBookOrCategoryReferenceRollsBackEntireTransaction() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        String invalidBookPayload = """
                {
                  "categories": [{"clientId": "cat-valid", "name": "ValidCat", "icon": "Food", "color": "#000000", "isDefault": false}],
                  "books": [{"clientId": "book-valid", "name": "ValidBook", "subtitle": "Sub", "archived": false}],
                  "expenses": [
                    {"clientId": "exp-bad", "description": "Orphan", "amount": 10.00, "credit": false, "date": "2026-12-01T10:00:00", "bookClientId": "missing-book"}
                  ],
                  "investments": [{"clientId": "inv-valid", "description": "ValidInv", "amount": 50.00}]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(invalidBookPayload))
                .andExpect(status().isBadRequest());

        // Entire transaction rolled back
        assertTrue(categoryRepository.findByUser(alice).isEmpty());
        assertTrue(bookRepository.findByUser(alice).isEmpty());
        assertTrue(expenseRepository.findByUser(alice).isEmpty());
        assertTrue(investmentRepository.findByUser(alice).isEmpty());

        String invalidCatPayload = """
                {
                  "books": [{"clientId": "book-valid", "name": "ValidBook", "subtitle": "Sub", "archived": false}],
                  "expenses": [
                    {"clientId": "exp-bad-cat", "description": "BadCat", "amount": 10.00, "credit": false, "date": "2026-12-01T10:00:00", "bookClientId": "book-valid", "categoryClientId": "missing-cat"}
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(invalidCatPayload))
                .andExpect(status().isBadRequest());

        assertTrue(bookRepository.findByUser(alice).isEmpty());
        assertTrue(expenseRepository.findByUser(alice).isEmpty());
    }

    @Test
    public void testCrossAccountMigrationAttemptsAreRejected() throws Exception {
        createUser("Alice", "alice@example.com", "pass123");
        User bob = createUser("Bob", "bob@example.com", "pass456");

        Book bobBook = new Book();
        bobBook.setName("Bob Secret Book");
        bobBook.setUser(bob);
        bobBook = bookRepository.save(bobBook);

        // 1. Unauthenticated rejected with 401
        mockMvc.perform(post("/api/sync/migrate")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isUnauthorized());

        // 2. Client-supplied target userId belonging to Bob while authenticated as Alice -> 403
        String hijackUserPayload = """
                {
                  "userId": %d,
                  "books": [{"clientId": "b1", "name": "Hijack", "subtitle": "", "archived": false}]
                }
                """.formatted(bob.getId());

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(hijackUserPayload))
                .andExpect(status().isForbidden());

        // 3. Expense referencing Bob's bookServerId while authenticated as Alice -> 400 and rollback
        String crossBookPayload = """
                {
                  "expenses": [
                    {"clientId": "exp-cross", "description": "Injected", "amount": 50.00, "credit": false, "date": "2026-12-01T10:00:00", "bookServerId": %d}
                  ]
                }
                """.formatted(bobBook.getId());

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(crossBookPayload))
                .andExpect(status().isBadRequest());

        assertTrue(expenseRepository.findByBookId(bobBook.getId()).isEmpty());
    }

    @Test
    public void testExistingCloudRecordsRemainUnchangedAndCustomNamesDoNotCollide() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        Category cloudFood = new Category();
        cloudFood.setName("Food");
        cloudFood.setIcon("Food");
        cloudFood.setColor("#111111");
        cloudFood.setUser(alice);
        cloudFood = categoryRepository.save(cloudFood);

        Book cloudBook = new Book();
        cloudBook.setName("Personal");
        cloudBook.setSubtitle("Original Cloud Subtitle");
        cloudBook.setArchived(false);
        cloudBook.setUser(alice);
        cloudBook = bookRepository.save(cloudBook);

        // Guest sends: default Food (links to existing cloudFood), plus custom book also named "Personal" (must NOT merge by name!)
        String payload = """
                {
                  "categories": [
                    {"clientId": "default-food", "name": "Food", "icon": "Food", "color": "#000000", "isDefault": true}
                  ],
                  "books": [
                    {"clientId": "guest-personal-uuid", "name": "Personal", "subtitle": "Guest Subtitle", "archived": false}
                  ],
                  "expenses": [
                    {"clientId": "guest-exp-1", "description": "Dinner", "amount": 45.00, "credit": false, "date": "2026-12-02T20:00:00", "bookClientId": "guest-personal-uuid", "categoryClientId": "default-food"}
                  ]
                }
                """;

        MvcResult res = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(payload))
                .andExpect(status().isOk())
                .andReturn();

        JsonNode json = objectMapper.readTree(res.getResponse().getContentAsString());
        assertEquals("LINKED_EXISTING", json.get("categories").get(0).get("status").asText());
        assertEquals(cloudFood.getId(), json.get("categories").get(0).get("serverId").asLong());
        assertEquals("CREATED", json.get("books").get(0).get("status").asText());

        // Existing cloudBook is completely untouched
        Book reloadedCloudBook = bookRepository.findById(cloudBook.getId()).orElseThrow();
        assertEquals("Original Cloud Subtitle", reloadedCloudBook.getSubtitle());

        // Both books exist distinctly for Alice
        assertEquals(2, bookRepository.findByUser(alice).size());
        // Food category was reused (no duplicate Food created)
        assertEquals(1, categoryRepository.findByUser(alice).size());
    }

    @Test
    public void testDecimalPrecisionAndRejectionOfExcessFractionalDigits() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        String exactPayload = """
                {
                  "books": [{"clientId": "b-dec", "name": "Decimal Book", "subtitle": "", "archived": false}],
                  "expenses": [
                    {"clientId": "e-1", "description": "Ten cents", "amount": 0.10, "credit": true, "date": "2026-12-01T10:00:00", "bookClientId": "b-dec"},
                    {"clientId": "e-2", "description": "Twenty cents", "amount": 0.20, "credit": true, "date": "2026-12-01T10:05:00", "bookClientId": "b-dec"},
                    {"clientId": "e-3", "description": "Big value", "amount": 999999999.99, "credit": false, "date": "2026-12-01T10:10:00", "bookClientId": "b-dec"}
                  ],
                  "investments": [
                    {"clientId": "i-1", "description": "Exact Inv", "amount": 12345.67}
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(exactPayload))
                .andExpect(status().isOk());

        BigDecimal e1 = expenseRepository.findByUserAndClientId(alice, "e-1").orElseThrow().getAmount();
        BigDecimal e2 = expenseRepository.findByUserAndClientId(alice, "e-2").orElseThrow().getAmount();
        BigDecimal e3 = expenseRepository.findByUserAndClientId(alice, "e-3").orElseThrow().getAmount();
        assertEquals(0, new BigDecimal("0.30").compareTo(e1.add(e2)));
        assertEquals(0, new BigDecimal("999999999.99").compareTo(e3));

        // >2 decimal places must be rejected rather than silently rounded or truncated
        String excessiveScalePayload = """
                {
                  "books": [{"clientId": "b-bad-scale", "name": "Should Rollback", "subtitle": "", "archived": false}],
                  "expenses": [
                    {"clientId": "e-bad-scale", "description": "Third decimal", "amount": 12.345, "credit": false, "date": "2026-12-01T10:00:00", "bookClientId": "b-bad-scale"}
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(excessiveScalePayload))
                .andExpect(status().isBadRequest());

        assertTrue(bookRepository.findByUserAndClientId(alice, "b-bad-scale").isEmpty());
    }

    @Test
    public void testConcurrentMigrationRequestsProduceZeroDuplicates() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");

        String payload = """
                {
                  "categories": [{"clientId": "cat-conc", "name": "ConcCat", "icon": "Food", "color": "#000000", "isDefault": false}],
                  "books": [{"clientId": "book-conc", "name": "ConcBook", "subtitle": "Concurrent", "archived": false}],
                  "expenses": [{"clientId": "exp-conc", "description": "ConcExp", "amount": 88.88, "credit": false, "date": "2026-12-01T12:00:00", "bookClientId": "book-conc", "categoryClientId": "cat-conc"}],
                  "investments": [{"clientId": "inv-conc", "description": "ConcInv", "amount": 1000.00}]
                }
                """;

        int threads = 6;
        ExecutorService pool = Executors.newFixedThreadPool(threads);
        CountDownLatch ready = new CountDownLatch(threads);
        CountDownLatch start = new CountDownLatch(1);
        List<Callable<Integer>> tasks = new ArrayList<>();

        for (int i = 0; i < threads; i++) {
            tasks.add(() -> {
                ready.countDown();
                start.await();
                MvcResult res = mockMvc.perform(post("/api/sync/migrate")
                                .header("Authorization", basicAuthHeader("alice@example.com", "pass123"))
                                .contentType(MediaType.APPLICATION_JSON)
                                .content(payload))
                        .andReturn();
                return res.getResponse().getStatus();
            });
        }

        List<Future<Integer>> futures = new ArrayList<>();
        for (Callable<Integer> task : tasks) {
            futures.add(pool.submit(task));
        }
        ready.await();
        start.countDown();

        for (Future<Integer> f : futures) {
            assertEquals(200, f.get());
        }
        pool.shutdown();

        assertEquals(1, categoryRepository.findByUser(alice).size());
        assertEquals(1, bookRepository.findByUser(alice).size());
        assertEquals(1, expenseRepository.findByUser(alice).size());
        assertEquals(1, investmentRepository.findByUser(alice).size());
    }

    @Test
    public void testExistingSyncEndpointsCompatibilityAndIdempotency() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        String auth = basicAuthHeader("alice@example.com", "pass123");

        // 1. Legacy creates without clientId still create distinct items
        mockMvc.perform(post("/books/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Legacy Book\",\"subtitle\":\"1\"}"))
                .andExpect(status().isCreated());

        mockMvc.perform(post("/books/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Legacy Book\",\"subtitle\":\"1\"}"))
                .andExpect(status().isCreated());

        assertEquals(2, bookRepository.findByUser(alice).size());

        // 2. Create with clientId is idempotent (201 then 200 with same ID)
        MvcResult c1 = mockMvc.perform(post("/books/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"clientId\":\"idem-book-1\",\"name\":\"Idem Book\",\"subtitle\":\"S\",\"archived\":true}"))
                .andExpect(status().isCreated())
                .andReturn();

        MvcResult c2 = mockMvc.perform(post("/books/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"clientId\":\"idem-book-1\",\"name\":\"Idem Book\",\"subtitle\":\"S\",\"archived\":true}"))
                .andExpect(status().isOk())
                .andReturn();

        long id1 = objectMapper.readTree(c1.getResponse().getContentAsString()).get("id").asLong();
        long id2 = objectMapper.readTree(c2.getResponse().getContentAsString()).get("id").asLong();
        assertEquals(id1, id2);
        assertTrue(bookRepository.findById(id1).orElseThrow().isArchived());

        // 3. readAll endpoints include clientId and serialize BigDecimal amounts
        MvcResult archRes = mockMvc.perform(get("/books/readAllArchived")
                        .header("Authorization", auth))
                .andExpect(status().isOk())
                .andReturn();
        JsonNode archArray = objectMapper.readTree(archRes.getResponse().getContentAsString());
        assertEquals(1, archArray.size());
        assertEquals("idem-book-1", archArray.get(0).get("clientId").asText());

        // 4. Idempotent expense create
        String expPayload = """
                {
                  "clientId": "idem-exp-1",
                  "description": "Snack",
                  "amount": 19.95,
                  "credit": false,
                  "date": "%s",
                  "book": {"id": %d}
                }
                """.formatted(LocalDateTime.now().withNano(0).toString(), id1);

        MvcResult e1 = mockMvc.perform(post("/expenses/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(expPayload))
                .andExpect(status().isCreated())
                .andReturn();

        MvcResult e2 = mockMvc.perform(post("/expenses/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(expPayload))
                .andExpect(status().isOk())
                .andReturn();

        assertEquals(
                objectMapper.readTree(e1.getResponse().getContentAsString()).get("id").asLong(),
                objectMapper.readTree(e2.getResponse().getContentAsString()).get("id").asLong()
        );
    }

    @Test
    public void testPhase2PostgresMigrationSqlFileIsValidAndSafe() throws Exception {
        ClassPathResource resource = new ClassPathResource("db/migration/V20261208_1__add_client_id_and_numeric_amounts.sql");
        assertTrue(resource.exists());

        try (InputStream in = resource.getInputStream()) {
            String sql = new String(in.readAllBytes(), StandardCharsets.UTF_8);
            assertTrue(sql.contains("client_id VARCHAR(64)"));
            assertTrue(sql.contains("NUMERIC(19, 2)"));
            assertTrue(sql.contains("uk_books_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL"));
            assertTrue(sql.contains("uk_categories_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL"));
            assertTrue(sql.contains("uk_expenses_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL"));
            assertTrue(sql.contains("uk_investments_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL"));
            assertTrue(sql.contains("refusing to silently round"));
            // M1 hardening assertions (check executable SQL body excluding single-line comments)
            String executableSql = sql.lines()
                    .filter(line -> !line.stripLeading().startsWith("--"))
                    .reduce("", (a, b) -> a + "\n" + b);
            assertFalse(executableSql.toUpperCase().contains("LIMIT 1"),
                    "Executable migration SQL must not pick an arbitrary table with LIMIT 1");
            assertTrue(sql.contains("pg_class") && sql.contains("pg_namespace"));
            assertTrue(sql.contains("v_match_count = 0") && sql.contains("v_match_count > 1"));
            assertTrue(sql.contains("non-finite amount"));
            assertTrue(sql.contains("v_amount_type <> 'numeric(19,2)'"));
        }

        // C1 ownership assertion: JPA entities must not declare @UniqueConstraint for client_id
        for (Class<?> entityClass : List.of(Book.class, Category.class, Expense.class, Investment.class)) {
            Table tableAnn = entityClass.getAnnotation(Table.class);
            assertNotNull(tableAnn);
            assertEquals(0, tableAnn.uniqueConstraints().length,
                    entityClass.getSimpleName() + " must delegate client_id partial unique index to SQL migration");
        }
    }

    @Test
    public void testExpenseAndInvestmentJsonAmountSerializationAndDeserialization() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        String auth = basicAuthHeader("alice@example.com", "pass123");

        Book book = new Book();
        book.setName("Main");
        book.setUser(alice);
        book = bookRepository.save(book);

        String expPayload = """
                {
                  "description": "Precision Coffee",
                  "amount": 123.45,
                  "credit": false,
                  "date": "2026-12-08T10:15:00",
                  "book": {"id": %d}
                }
                """.formatted(book.getId());

        MvcResult expCreateRes = mockMvc.perform(post("/expenses/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(expPayload))
                .andExpect(status().isCreated())
                .andReturn();

        JsonNode expCreatedJson = objectMapper.readTree(expCreateRes.getResponse().getContentAsString());
        assertTrue(expCreatedJson.has("amount"));
        assertTrue(expCreatedJson.get("amount").isNumber(), "Expense amount must serialize as JSON number");
        assertEquals(0, new BigDecimal("123.45").compareTo(expCreatedJson.get("amount").decimalValue()));

        MvcResult expReadRes = mockMvc.perform(get("/expenses/readAll")
                        .header("Authorization", auth))
                .andExpect(status().isOk())
                .andReturn();
        JsonNode expReadArray = objectMapper.readTree(expReadRes.getResponse().getContentAsString());
        assertEquals(1, expReadArray.size());
        assertTrue(expReadArray.get(0).get("amount").isNumber());
        assertEquals(0, new BigDecimal("123.45").compareTo(expReadArray.get(0).get("amount").decimalValue()));

        String invPayload = """
                {
                  "description": "Treasury Bond",
                  "amount": 9876.50
                }
                """;

        MvcResult invCreateRes = mockMvc.perform(post("/investments/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(invPayload))
                .andExpect(status().isCreated())
                .andReturn();

        JsonNode invCreatedJson = objectMapper.readTree(invCreateRes.getResponse().getContentAsString());
        assertTrue(invCreatedJson.has("amount"));
        assertTrue(invCreatedJson.get("amount").isNumber(), "Investment amount must serialize as JSON number");
        assertEquals(0, new BigDecimal("9876.50").compareTo(invCreatedJson.get("amount").decimalValue()));

        MvcResult invReadRes = mockMvc.perform(get("/investments/readAll")
                        .header("Authorization", auth))
                .andExpect(status().isOk())
                .andReturn();
        JsonNode invReadArray = objectMapper.readTree(invReadRes.getResponse().getContentAsString());
        assertEquals(1, invReadArray.size());
        assertTrue(invReadArray.get(0).get("amount").isNumber());
        assertEquals(0, new BigDecimal("9876.50").compareTo(invReadArray.get(0).get("amount").decimalValue()));
    }

    @Test
    public void testStrictPrecisionOnExpenseAndInvestmentCreateAndEdit() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        String auth = basicAuthHeader("alice@example.com", "pass123");

        Book book = new Book();
        book.setName("Strict");
        book.setUser(alice);
        book = bookRepository.save(book);

        // Accepted <=2 meaningful decimal places (including trailing zeros beyond 2 decimals) and null -> 0.00
        for (String amountLiteral : List.of("12.34", "12.3", "12.3400", "null")) {
            String expBody = """
                    {"description": "Valid", "amount": %s, "credit": false, "date": "2026-12-08T10:00:00", "book": {"id": %d}}
                    """.formatted(amountLiteral, book.getId());
            mockMvc.perform(post("/expenses/create")
                            .header("Authorization", auth)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(expBody))
                    .andExpect(status().isCreated());

            String invBody = """
                    {"description": "Valid Inv", "amount": %s}
                    """.formatted(amountLiteral);
            mockMvc.perform(post("/investments/create")
                            .header("Authorization", auth)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(invBody))
                    .andExpect(status().isCreated());
        }

        // Rejected >2 meaningful decimal places on create
        String badExpBody = """
                {"description": "Invalid", "amount": 12.345, "credit": false, "date": "2026-12-08T10:00:00", "book": {"id": %d}}
                """.formatted(book.getId());
        mockMvc.perform(post("/expenses/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(badExpBody))
                .andExpect(status().isBadRequest());

        mockMvc.perform(post("/investments/create")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"description\": \"Invalid Inv\", \"amount\": 12.345}"))
                .andExpect(status().isBadRequest());

        // Edit endpoints also enforce strict precision without rounding and preserve existing values on 400
        Expense savedExp = expenseRepository.findByUser(alice).get(0);
        BigDecimal originalExpAmount = savedExp.getAmount();
        mockMvc.perform(put("/expenses/edit/" + savedExp.getId())
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"description\": \"Still Bad\", \"amount\": 12.345, \"credit\": false, \"date\": \"2026-12-08T10:00:00\"}"))
                .andExpect(status().isBadRequest());
        assertEquals(0, originalExpAmount.compareTo(expenseRepository.findById(savedExp.getId()).orElseThrow().getAmount()));

        mockMvc.perform(put("/expenses/edit/" + savedExp.getId())
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"description\": \"Updated\", \"amount\": 45.6000, \"credit\": false, \"date\": \"2026-12-08T10:00:00\"}"))
                .andExpect(status().isOk());
        assertEquals(0, new BigDecimal("45.60").compareTo(expenseRepository.findById(savedExp.getId()).orElseThrow().getAmount()));

        Investment savedInv = investmentRepository.findByUser(alice).get(0);
        BigDecimal originalInvAmount = savedInv.getAmount();
        mockMvc.perform(put("/investments/edit/" + savedInv.getId())
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"description\": \"Bad Inv Edit\", \"amount\": 12.345}"))
                .andExpect(status().isBadRequest());
        assertEquals(0, originalInvAmount.compareTo(investmentRepository.findById(savedInv.getId()).orElseThrow().getAmount()));
    }

    @Test
    public void testMigrationConflictDetectionForAllExpenseAndCategoryFields() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        String auth = basicAuthHeader("alice@example.com", "pass123");

        String initialPayload = """
                {
                  "categories": [
                    {"clientId": "cat-1", "name": "Dining", "icon": "Food", "color": "#111111", "isDefault": false},
                    {"clientId": "cat-2", "name": "Transit", "icon": "Travel", "color": "#222222", "isDefault": false}
                  ],
                  "books": [
                    {"clientId": "book-1", "name": "Primary", "subtitle": "One", "archived": false},
                    {"clientId": "book-2", "name": "Secondary", "subtitle": "Two", "archived": false}
                  ],
                  "expenses": [
                    {
                      "clientId": "exp-1",
                      "description": "Lunch",
                      "amount": 25.00,
                      "credit": false,
                      "date": "2026-12-08T12:00:00Z",
                      "bookClientId": "book-1",
                      "categoryClientId": "cat-1"
                    }
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(initialPayload))
                .andExpect(status().isOk());

        // Same payload on retry -> 0 conflicts
        MvcResult identicalRetry = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(initialPayload))
                .andExpect(status().isOk())
                .andReturn();
        assertEquals(0, objectMapper.readTree(identicalRetry.getResponse().getContentAsString()).get("conflicts").size());

        // Differing category icon, category color, expense date, expense book, expense category -> all flagged without overwriting
        String conflictingPayload = """
                {
                  "categories": [
                    {"clientId": "cat-1", "name": "Dining", "icon": "Coffee", "color": "#111111", "isDefault": false},
                    {"clientId": "cat-2", "name": "Transit", "icon": "Travel", "color": "#999999", "isDefault": false}
                  ],
                  "books": [
                    {"clientId": "book-1", "name": "Primary", "subtitle": "One", "archived": false},
                    {"clientId": "book-2", "name": "Secondary", "subtitle": "Two", "archived": false}
                  ],
                  "expenses": [
                    {
                      "clientId": "exp-1",
                      "description": "Lunch",
                      "amount": 25.00,
                      "credit": false,
                      "date": "2026-12-08T15:00:00Z",
                      "bookClientId": "book-1",
                      "categoryClientId": "cat-1"
                    }
                  ]
                }
                """;
        MvcResult conflictRes1 = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(conflictingPayload))
                .andExpect(status().isOk())
                .andReturn();
        assertEquals(3, objectMapper.readTree(conflictRes1.getResponse().getContentAsString()).get("conflicts").size());

        // Test changed book and changed category independently
        String changedBookPayload = """
                {
                  "expenses": [
                    {
                      "clientId": "exp-1",
                      "description": "Lunch",
                      "amount": 25.00,
                      "credit": false,
                      "date": "2026-12-08T12:00:00Z",
                      "bookClientId": "book-2",
                      "categoryClientId": "cat-1"
                    }
                  ]
                }
                """;
        MvcResult changedBookRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(changedBookPayload))
                .andExpect(status().isOk())
                .andReturn();
        JsonNode changedBookConflicts = objectMapper.readTree(changedBookRes.getResponse().getContentAsString()).get("conflicts");
        assertEquals(1, changedBookConflicts.size());
        assertEquals("EXPENSE", changedBookConflicts.get(0).get("entityType").asText());

        String changedCategoryPayload = """
                {
                  "expenses": [
                    {
                      "clientId": "exp-1",
                      "description": "Lunch",
                      "amount": 25.00,
                      "credit": false,
                      "date": "2026-12-08T12:00:00Z",
                      "bookClientId": "book-1",
                      "categoryClientId": "cat-2"
                    }
                  ]
                }
                """;
        MvcResult changedCatRes = mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(changedCategoryPayload))
                .andExpect(status().isOk())
                .andReturn();
        assertEquals(1, objectMapper.readTree(changedCatRes.getResponse().getContentAsString()).get("conflicts").size());

        // Cloud records remain strictly preserved with original attributes
        Category preservedCat1 = categoryRepository.findByUserAndClientId(alice, "cat-1").orElseThrow();
        Category preservedCat2 = categoryRepository.findByUserAndClientId(alice, "cat-2").orElseThrow();
        assertEquals("Food", preservedCat1.getIcon());
        assertEquals("#222222", preservedCat2.getColor());

        Expense preservedExp = expenseRepository.findByUserAndClientId(alice, "exp-1").orElseThrow();
        assertEquals(LocalDateTime.of(2026, 12, 8, 12, 0, 0), preservedExp.getDate());
        assertEquals("book-1", preservedExp.getBook().getClientId());
        assertEquals("cat-1", preservedExp.getCategory().getClientId());
    }

    @Test
    public void testMigrationExpenseDateFormatsLocalOffsetAndUtc() throws Exception {
        User alice = createUser("Alice", "alice@example.com", "pass123");
        String auth = basicAuthHeader("alice@example.com", "pass123");

        String payload = """
                {
                  "books": [
                    {"clientId": "b-tz", "name": "Timezone Book", "subtitle": "", "archived": false}
                  ],
                  "expenses": [
                    {
                      "clientId": "exp-local",
                      "description": "Local Naive",
                      "amount": 10.00,
                      "credit": false,
                      "date": "2026-12-08T19:30:00",
                      "bookClientId": "b-tz"
                    },
                    {
                      "clientId": "exp-ist",
                      "description": "Offset +05:30",
                      "amount": 20.00,
                      "credit": false,
                      "date": "2026-12-08T19:30:00+05:30",
                      "bookClientId": "b-tz"
                    },
                    {
                      "clientId": "exp-utc",
                      "description": "UTC Z",
                      "amount": 30.00,
                      "credit": false,
                      "date": "2026-12-08T14:00:00Z",
                      "bookClientId": "b-tz"
                    }
                  ]
                }
                """;

        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(payload))
                .andExpect(status().isOk());

        Expense expLocal = expenseRepository.findByUserAndClientId(alice, "exp-local").orElseThrow();
        Expense expIst = expenseRepository.findByUserAndClientId(alice, "exp-ist").orElseThrow();
        Expense expUtc = expenseRepository.findByUserAndClientId(alice, "exp-utc").orElseThrow();

        // Naive local timestamp is preserved verbatim; offset +05:30 and Z normalize consistently to UTC 14:00
        assertEquals(LocalDateTime.of(2026, 12, 8, 19, 30, 0), expLocal.getDate());
        assertEquals(LocalDateTime.of(2026, 12, 8, 14, 0, 0), expIst.getDate());
        assertEquals(LocalDateTime.of(2026, 12, 8, 14, 0, 0), expUtc.getDate());
        assertEquals(expIst.getDate(), expUtc.getDate());
        assertNotEquals(expLocal.getDate(), expIst.getDate());

        // Invalid date string is rejected with 400 Bad Request
        String invalidDatePayload = """
                {
                  "books": [{"clientId": "b-bad-tz", "name": "Bad", "subtitle": "", "archived": false}],
                  "expenses": [
                    {"clientId": "exp-bad-tz", "description": "Bad", "amount": 5.00, "credit": false, "date": "not-a-timestamp", "bookClientId": "b-bad-tz"}
                  ]
                }
                """;
        mockMvc.perform(post("/api/sync/migrate")
                        .header("Authorization", auth)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(invalidDatePayload))
                .andExpect(status().isBadRequest());
        assertTrue(bookRepository.findByUserAndClientId(alice, "b-bad-tz").isEmpty());
    }
}
