--liquibase formatted sql

--changeset devarshi:6
--comment Log every Add or Update from the data buttons: who, when, which button, and the values before and after
CREATE TABLE data_action_log (
    action_id BIGINT AUTO_INCREMENT PRIMARY KEY,
    executed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP NOT NULL,
    executed_by VARCHAR(255) NOT NULL,
    button_selected VARCHAR(32) NOT NULL,
    action_status VARCHAR(20) NOT NULL,
    record_id INT,
    before_values VARCHAR(1000),
    after_values VARCHAR(1000),
    detail VARCHAR(500)
);

CREATE INDEX idx_data_action_log_when ON data_action_log (executed_at);
--rollback DROP TABLE data_action_log;
