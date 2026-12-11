package com.ndevstudio.expensetracker.service;

import com.ndevstudio.expensetracker.entity.Book;
import com.ndevstudio.expensetracker.entity.Expense;
import com.ndevstudio.expensetracker.entity.User;
import com.ndevstudio.expensetracker.repository.BookRepository;
import com.ndevstudio.expensetracker.repository.ExpenseRepository;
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
public class BookService {
    private final BookRepository bookRepository;
    private final UserRepository userRepository;
    private final ExpenseRepository expenseRepository;

    @Autowired
    BookService(BookRepository bookRepository, UserRepository userRepository, ExpenseRepository expenseRepository) {
        this.bookRepository = bookRepository;
        this.userRepository = userRepository;
        this.expenseRepository = expenseRepository;
    }

    //Read
    public ResponseEntity<List<Book>> readAllBooks(Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        List<Book> books = bookRepository.findByUserAndArchived(user, false);
        return new ResponseEntity<>(books, HttpStatus.OK);
    }

    public ResponseEntity<List<Book>> readArchivedBooks(Authentication authentication){
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        List<Book> books = bookRepository.findByUserAndArchived(user,true);
        return new ResponseEntity<>(books,HttpStatus.OK);
    }

    //Create (idempotent when clientId is provided)
    @Transactional(rollbackFor = Exception.class)
    public ResponseEntity<Book> createBook(Book newBook, Authentication authentication) {
        String email = authentication.getName();
        User authUser = userRepository.findByEmail(email).orElseThrow();

        String clientId;
        try {
            clientId = MoneyPrecision.normalizeOptionalClientId(newBook.getClientId());
        } catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, ex.getMessage());
        }

        if (clientId != null) {
            User lockedUser = userRepository.findByIdForUpdate(authUser.getId()).orElseThrow();
            Optional<Book> existing = bookRepository.findByUserAndClientId(lockedUser, clientId);
            if (existing.isPresent()) {
                return new ResponseEntity<>(existing.get(), HttpStatus.OK);
            }
            newBook.setUser(lockedUser);
        } else {
            newBook.setUser(authUser);
        }

        newBook.setId(null);
        newBook.setClientId(clientId);
        Book b = bookRepository.save(newBook);
        return new ResponseEntity<>(b, HttpStatus.CREATED);
    }

    //Update
    public ResponseEntity<Book> updateBook(Book newBook, long id, Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Book oldBook = bookRepository.findById(id).orElse(null);
        if (oldBook == null) {
            return new ResponseEntity<>(null, HttpStatus.NOT_FOUND);
        }
        if (!(oldBook.getUser().getId() == user.getId())) {
            return new ResponseEntity<>(
                    null,
                    HttpStatus.UNAUTHORIZED
            );
        }
        oldBook.setName(newBook.getName());
        oldBook.setSubtitle(newBook.getSubtitle());
        bookRepository.save(oldBook);
        return new ResponseEntity<>(oldBook, HttpStatus.OK);
    }

    //Delete
    @Transactional(rollbackFor = Exception.class)
    public ResponseEntity<String> deleteBook(long id, Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Book b = bookRepository.findById(id).orElse(null);
        if (b == null) {
            return new ResponseEntity<>("Book not found", HttpStatus.NOT_FOUND);
        }

        if (!(b.getUser().getId() == user.getId())) {
            return new ResponseEntity<>("Unauthorized", HttpStatus.UNAUTHORIZED);
        }

        bookRepository.delete(b);
        return new ResponseEntity<>("Book deleted", HttpStatus.OK);
    }

    public ResponseEntity<String> archiveBook(long id, Authentication authentication) {

        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Book book = bookRepository.findById(id).orElse(null);
        if (book == null)
            return new ResponseEntity<>("Book not found", HttpStatus.NOT_FOUND);

        if (book.getUser().getId() != user.getId())
            return new ResponseEntity<>("Unauthorized", HttpStatus.UNAUTHORIZED);
        book.setArchived(true);
        bookRepository.save(book);
        return new ResponseEntity<>("Book archived", HttpStatus.OK);
    }

    public ResponseEntity<String> restoreBook(long id, Authentication authentication) {
        String email = authentication.getName();
        User user = userRepository.findByEmail(email).orElseThrow();
        Book book = bookRepository.findById(id).orElse(null);
        if (book == null)
            return new ResponseEntity<>("Book not found", HttpStatus.NOT_FOUND);
        if (book.getUser().getId() != user.getId())
            return new ResponseEntity<>("Unauthorized", HttpStatus.UNAUTHORIZED);
        book.setArchived(false);
        bookRepository.save(book);
        return new ResponseEntity<>("Book restored", HttpStatus.OK);
    }
}