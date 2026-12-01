--liquibase formatted sql

--changeset devarshi:7
--comment Update user 2: name
UPDATE users SET name = 'Ravi Kumar' WHERE id = 2;
--rollback UPDATE users SET name = 'Ravi' WHERE id = 2;
