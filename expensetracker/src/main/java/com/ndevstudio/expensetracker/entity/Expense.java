package com.ndevstudio.expensetracker.entity;

import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.OnDelete;
import org.hibernate.annotations.OnDeleteAction;

import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * Expense entity.
 * <p>
 * Schema ownership note: per-user {@code client_id} uniqueness is intentionally enforced
 * in PostgreSQL via the partial unique index {@code uk_expenses_user_client_id}
 * ({@code (user_id, client_id) WHERE client_id IS NOT NULL}) defined in
 * {@code db/migration/V20261208_1__add_client_id_and_numeric_amounts.sql}, rather than via
 * JPA {@code @UniqueConstraint} (which Hibernate {@code ddl-auto=update} would emit as a
 * conflicting non-partial unique constraint).
 */
@Entity
@Table(
        name = "Expenses",
        indexes = {
                @Index(name = "idx_expenses_book_id", columnList = "book_id")
        }
)
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class Expense {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private long id;

    @Column(name = "client_id", length = 64)
    private String clientId;

    @Column(precision = 19, scale = 2)
    private BigDecimal amount;

    private String description;
    private boolean isCredit;
    private LocalDateTime date;

    @ManyToOne
    @JoinColumn(name = "category_id")
    private Category category;

    @ManyToOne
    @JoinColumn(name = "book_id")
    @OnDelete(action = OnDeleteAction.CASCADE)
    private Book book;

    @ManyToOne
    @JoinColumn(name = "user_id")
    private User user;

    public void setAmount(BigDecimal amount) {
        this.amount = amount;
    }
}
