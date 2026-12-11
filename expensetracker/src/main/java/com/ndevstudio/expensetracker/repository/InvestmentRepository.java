package com.ndevstudio.expensetracker.repository;

import com.ndevstudio.expensetracker.entity.Investment;
import com.ndevstudio.expensetracker.entity.User;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

@Repository
public interface InvestmentRepository extends JpaRepository<Investment, Long> {
    List<Investment> findByUser(User user);
    Optional<Investment> findByUserAndClientId(User user, String clientId);
    void deleteByUser(User user);
}
