package com.ndevstudio.expensetracker.entity;

import jakarta.persistence.*;
import lombok.*;

/**
 * Category entity.
 * <p>
 * Schema ownership note: per-user {@code client_id} uniqueness is intentionally enforced
 * in PostgreSQL via the partial unique index {@code uk_categories_user_client_id}
 * ({@code (user_id, client_id) WHERE client_id IS NOT NULL}) defined in
 * {@code db/migration/V20261208_1__add_client_id_and_numeric_amounts.sql}, rather than via
 * JPA {@code @UniqueConstraint} (which Hibernate {@code ddl-auto=update} would emit as a
 * conflicting non-partial unique constraint).
 */
@Entity
@Table(name = "categories")
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class Category {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "client_id", length = 64)
    private String clientId;

    private String name;

    private String icon;

    private String color;

    @ManyToOne
    @JoinColumn(name = "user_id")
    private User user;
}