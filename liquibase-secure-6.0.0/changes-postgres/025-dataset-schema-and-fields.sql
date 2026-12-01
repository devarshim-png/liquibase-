--liquibase formatted sql

--changeset devarshi:25
--comment Dataset schemas and their fields. Add, update, delete, and revert act on these, not on row data.
CREATE TABLE dataset_schema (
    schema_id INT PRIMARY KEY,
    name VARCHAR(255) NOT NULL UNIQUE,
    description VARCHAR(1000),
    owner_name VARCHAR(255) NOT NULL
);

CREATE TABLE dataset_field (
    field_id INT PRIMARY KEY,
    schema_id INT NOT NULL REFERENCES dataset_schema (schema_id),
    field_name VARCHAR(255) NOT NULL,
    data_type VARCHAR(64) NOT NULL,
    nullable_flag VARCHAR(3) NOT NULL,
    description VARCHAR(1000),
    CONSTRAINT uq_dataset_field_name UNIQUE (schema_id, field_name),
    CONSTRAINT ck_dataset_field_nullable CHECK (nullable_flag IN ('yes', 'no')),
    CONSTRAINT ck_dataset_field_type CHECK (data_type IN (
        'VARCHAR', 'INTEGER', 'BIGINT', 'DECIMAL', 'BOOLEAN', 'DATE', 'TIMESTAMP', 'TEXT'
    ))
);

CREATE INDEX idx_dataset_field_schema ON dataset_field (schema_id);

ALTER TABLE data_action_log ADD COLUMN entity_kind VARCHAR(20);
ALTER TABLE data_action_log ADD COLUMN reverts_action_id BIGINT;
ALTER TABLE data_action_log ALTER COLUMN before_values TYPE VARCHAR(4000);
ALTER TABLE data_action_log ALTER COLUMN after_values TYPE VARCHAR(4000);

CREATE INDEX idx_data_action_log_entity ON data_action_log (entity_kind, record_id, action_id);
--rollback DROP INDEX idx_data_action_log_entity;
--rollback ALTER TABLE data_action_log ALTER COLUMN after_values TYPE VARCHAR(1000);
--rollback ALTER TABLE data_action_log ALTER COLUMN before_values TYPE VARCHAR(1000);
--rollback ALTER TABLE data_action_log DROP COLUMN reverts_action_id;
--rollback ALTER TABLE data_action_log DROP COLUMN entity_kind;
--rollback DROP TABLE dataset_field;
--rollback DROP TABLE dataset_schema;
