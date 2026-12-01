--liquibase formatted sql

--changeset devarshi:40
--comment Record the role on every action, and track tables and stored queries beside schemas and fields.
ALTER TABLE data_action_log ADD COLUMN actor_role VARCHAR(20) NOT NULL DEFAULT 'unassigned';
ALTER TABLE data_action_log ADD CONSTRAINT ck_data_action_actor_role CHECK (actor_role IN ('developer', 'poweruser', 'unassigned'));
CREATE INDEX idx_data_action_log_who ON data_action_log (executed_by, actor_role, executed_at);

CREATE TABLE dataset_table (
    table_id INT PRIMARY KEY,
    schema_id INT NOT NULL REFERENCES dataset_schema (schema_id),
    table_name VARCHAR(255) NOT NULL,
    description VARCHAR(1000),
    CONSTRAINT uq_dataset_table_name UNIQUE (schema_id, table_name)
);

CREATE INDEX idx_dataset_table_schema ON dataset_table (schema_id);

CREATE TABLE dataset_query (
    query_id INT PRIMARY KEY,
    query_name VARCHAR(255) NOT NULL UNIQUE,
    sql_text VARCHAR(2000) NOT NULL,
    description VARCHAR(1000)
);

CREATE VIEW v_who_did_what AS
SELECT action_id,
       executed_at,
       executed_by,
       actor_role,
       button_selected,
       entity_kind,
       action_status,
       record_id,
       before_values,
       after_values,
       detail,
       reverts_action_id
FROM data_action_log;
--rollback DROP VIEW v_who_did_what;
--rollback DROP TABLE dataset_query;
--rollback DROP TABLE dataset_table;
--rollback DROP INDEX idx_data_action_log_who;
--rollback ALTER TABLE data_action_log DROP CONSTRAINT ck_data_action_actor_role;
--rollback ALTER TABLE data_action_log DROP COLUMN actor_role;
