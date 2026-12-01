--liquibase formatted sql

--changeset devarshi:4
--comment Audit log of who applied each database change and when. One row per changeset per environment.
CREATE TABLE schema_change_audit (
    audit_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    environment VARCHAR(32) NOT NULL,
    changeset_id VARCHAR(255) NOT NULL,
    changeset_author VARCHAR(255) NOT NULL,
    executed_by VARCHAR(255) NOT NULL,
    executed_at TIMESTAMP NOT NULL,
    logged_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP NOT NULL,
    filename VARCHAR(500),
    description VARCHAR(500),
    change_comment VARCHAR(1000),
    exec_type VARCHAR(20),
    deployment_id VARCHAR(32),
    order_executed INT NOT NULL,
    actor_source VARCHAR(20) NOT NULL,
    run_token VARCHAR(64),
    CONSTRAINT uq_schema_change_audit UNIQUE (environment, order_executed)
);

CREATE INDEX idx_schema_change_audit_when ON schema_change_audit (executed_at);
--rollback DROP TABLE schema_change_audit;

--changeset devarshi:5
--comment Readable list of who changed the database and when
CREATE VIEW v_who_changed_the_database AS
SELECT
    executed_at,
    executed_by,
    changeset_author,
    changeset_id,
    environment,
    change_comment,
    description,
    filename,
    actor_source,
    order_executed
FROM schema_change_audit;
--rollback DROP VIEW v_who_changed_the_database;
