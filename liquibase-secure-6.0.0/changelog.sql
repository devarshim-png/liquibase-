--liquibase formatted sql

--changeset your.name:1
CREATE TABLE users (
    id INT PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE
);

-- changeset devarshi:2
ALTER TABLE users ADD COLUMN shipped_at TIMESTAMP;
-- rollback ALTER TABLE users DROP COLUMN shipped_at;

-- changeset devarshi:3
INSERT INTO users (id, name, email, shipped_at) VALUES
    (1, 'Asha', 'asha@example.com', TIMESTAMP '2026-10-29 09:00:00'),
    (2, 'Ravi', 'ravi@example.com', NULL);
-- rollback DELETE FROM users WHERE id IN (1, 2);