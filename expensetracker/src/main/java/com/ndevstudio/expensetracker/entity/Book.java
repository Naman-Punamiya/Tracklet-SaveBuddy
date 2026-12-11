package com.ndevstudio.expensetracker.entity;

import jakarta.persistence.*;
import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

/**
 * Book entity.
 * <p>
 * Schema ownership note: per-user {@code client_id} uniqueness is intentionally enforced
 * in PostgreSQL via the partial unique index {@code uk_books_user_client_id}
 * ({@code (user_id, client_id) WHERE client_id IS NOT NULL}) defined in
 * {@code db/migration/V20261208_1__add_client_id_and_numeric_amounts.sql}, rather than via
 * JPA {@code @UniqueConstraint} (which Hibernate {@code ddl-auto=update} would emit as a
 * conflicting non-partial unique constraint).
 */
@Entity
@Table(name = "Books")
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class Book {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "client_id", length = 64)
    private String clientId;

    private String name;

    private String subtitle;

    private boolean archived = false;

    @ManyToOne
    @JoinColumn(name = "user_id")
    private User user;
}