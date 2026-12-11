package com.ndevstudio.expensetracker.service;

import com.ndevstudio.expensetracker.entity.Category;
import com.ndevstudio.expensetracker.entity.Expense;
import com.ndevstudio.expensetracker.entity.User;
import com.ndevstudio.expensetracker.repository.CategoryRepository;
import com.ndevstudio.expensetracker.repository.UserRepository;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.Optional;

@Service
public class CategoryService {
    private CategoryRepository categoryRepository;
    private UserRepository userRepository;

    @Autowired
    CategoryService(CategoryRepository categoryRepository, UserRepository userRepository) {
        this.categoryRepository = categoryRepository;
        this.userRepository = userRepository;
    }

    //Read
    public ResponseEntity<List<Category>> readAllCategory(Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        List<Category> categories = categoryRepository.findByUserId(user.getId());
        return new ResponseEntity<>(categories, HttpStatus.OK);
    }

    //Create (idempotent when clientId is provided)
    @Transactional(rollbackFor = Exception.class)
    public ResponseEntity<Category> createCategory(Category newCategory, Authentication authentication) {
        String email = authentication.getName();
        User authUser = userRepository.findByEmail(email).orElseThrow();

        String clientId;
        try {
            clientId = MoneyPrecision.normalizeOptionalClientId(newCategory.getClientId());
        } catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, ex.getMessage());
        }

        if (clientId != null) {
            User lockedUser = userRepository.findByIdForUpdate(authUser.getId()).orElseThrow();
            Optional<Category> existing = categoryRepository.findByUserAndClientId(lockedUser, clientId);
            if (existing.isPresent()) {
                return new ResponseEntity<>(existing.get(), HttpStatus.OK);
            }
            newCategory.setUser(lockedUser);
        } else {
            newCategory.setUser(authUser);
        }

        newCategory.setId(null);
        newCategory.setClientId(clientId);
        Category c = categoryRepository.save(newCategory);
        return new ResponseEntity<>(c, HttpStatus.CREATED);
    }

    //Update
    public ResponseEntity<Category> updateCategory(Category newCategory, long id, Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Category oldCategory = categoryRepository.findById(id).orElse(null);
        if (oldCategory == null) {
            return new ResponseEntity<>(null, HttpStatus.NOT_FOUND);
        }
        if (oldCategory.getUser().getId() != user.getId()) {
            return new ResponseEntity<>(null, HttpStatus.UNAUTHORIZED);
        }
        oldCategory.setName(newCategory.getName());
        oldCategory.setIcon(newCategory.getIcon());
        oldCategory.setColor(newCategory.getColor());
        categoryRepository.save(oldCategory);
        return new ResponseEntity<>(oldCategory, HttpStatus.OK);
    }

    //Delete
    public ResponseEntity<String> deleteCategory(long id, Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Category category = categoryRepository.findById(id).orElse(null);
        if (category == null) {
            return new ResponseEntity<>("Category not found", HttpStatus.NOT_FOUND);
        }
        if (category.getUser().getId() != user.getId()) {
            return new ResponseEntity<>("Unauthorized", HttpStatus.UNAUTHORIZED);
        }
        categoryRepository.delete(category);
        return new ResponseEntity<>("Category deleted", HttpStatus.OK);
    }
}