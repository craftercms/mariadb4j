1. Run a docker with correct MariaDB version:
    ```shell
    docker run wodby/mariadb:12.3.4-r5
    ```

2. Rename `DBs/mariaDB4j-db-alpine64-12.3.4` directory with to new version
3. Run `copy-from-container.sh`
   ```shell
   ./copy-from-container.sh <container_id>
   ```
