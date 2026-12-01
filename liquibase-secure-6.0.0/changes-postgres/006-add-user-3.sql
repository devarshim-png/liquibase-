--liquibase formatted sql

--changeset devarshi:6
--comment Add user 3 Meera
INSERT INTO users (id, name, email, shipped_at) VALUES (3, 'Meera', 'meera@example.com', NULL);
--rollback DELETE FROM users WHERE id = 3;
