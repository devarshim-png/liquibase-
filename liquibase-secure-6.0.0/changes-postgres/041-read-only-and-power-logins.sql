--liquibase formatted sql

--changeset devarshi:41
--comment Separate logins. The developer login can read. The power user login is the key the pipeline checks before Liquibase writes. Neither login can change objects on its own.
CREATE ROLE lb_developer LOGIN PASSWORD 'developer';
CREATE ROLE lb_poweruser LOGIN PASSWORD 'poweruser';
GRANT CONNECT ON DATABASE demo TO lb_developer;
GRANT CONNECT ON DATABASE demo TO lb_poweruser;
GRANT USAGE ON SCHEMA public TO lb_developer;
GRANT USAGE ON SCHEMA public TO lb_poweruser;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO lb_developer;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO lb_poweruser;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO lb_developer;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO lb_poweruser;
--rollback ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE SELECT ON TABLES FROM lb_poweruser;
--rollback ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE SELECT ON TABLES FROM lb_developer;
--rollback REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM lb_poweruser;
--rollback REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM lb_developer;
--rollback REVOKE USAGE ON SCHEMA public FROM lb_poweruser;
--rollback REVOKE USAGE ON SCHEMA public FROM lb_developer;
--rollback REVOKE CONNECT ON DATABASE demo FROM lb_poweruser;
--rollback REVOKE CONNECT ON DATABASE demo FROM lb_developer;
--rollback DROP ROLE lb_poweruser;
--rollback DROP ROLE lb_developer;
