#!/bin/bash

# Custom entrypoint that initializes database from seed data
set -e

DATA_DIR="/data/db"
SEED_DIR="/seed"

# Start MongoDB in the background
echo "Starting MongoDB..."
mongod --fork --logpath /var/log/mongodb.log --bind_ip_all

# Wait for MongoDB to be ready
echo "Waiting for MongoDB to be ready..."
until mongosh --eval "db.adminCommand('ping')" &>/dev/null; do
    sleep 1
done
echo "MongoDB is ready!"

# Check if we need to initialize the database
USER_DBS=$(mongosh --quiet --eval 'db.adminCommand("listDatabases").databases' | grep -v 'admin\|local\|config' | grep 'name:' | wc -l)

if [ "$USER_DBS" -eq 0 ]; then
    echo "No user databases found. Initializing from seed data..."
    
    # Find snapshot directories, prioritize 'latest' folder
    if [ -d "$SEED_DIR/latest" ]; then
        SNAPSHOT="$SEED_DIR/latest/"
        echo "Using 'latest' snapshot: $SNAPSHOT"
    else
        SNAPSHOT_DIRS=$(ls -d $SEED_DIR/*/ 2>/dev/null | sort -r)
        
        if [ -z "$SNAPSHOT_DIRS" ]; then
            echo "No snapshot directories found in $SEED_DIR"
            SNAPSHOT=""
        else
            # Use the first (latest) snapshot
            SNAPSHOT=$(echo "$SNAPSHOT_DIRS" | head -n 1)
            echo "Using snapshot: $SNAPSHOT"
        fi
    fi
    
    if [ -n "$SNAPSHOT" ]; then
        
        # Iterate through database folders in the snapshot
        for DB_DIR in "$SNAPSHOT"*/; do
            if [ -d "$DB_DIR" ]; then
                DB_NAME=$(basename "$DB_DIR")
                echo "Processing database: $DB_NAME"
                
                # Iterate through collection files in the database folder
                for COLLECTION_FILE in "$DB_DIR"*.json; do
                    if [ -f "$COLLECTION_FILE" ]; then
                        COLLECTION_NAME=$(basename "$COLLECTION_FILE" .json)
                        echo "  Importing collection: $COLLECTION_NAME"
                        
                        # Import the JSON array into MongoDB
                        mongoimport --host localhost --db "$DB_NAME" \
                                   --collection "$COLLECTION_NAME" \
                                   --file "$COLLECTION_FILE" \
                                   --jsonArray \
                                   --quiet
                        
                        if [ $? -eq 0 ]; then
                            echo "  ✓ Successfully imported $COLLECTION_NAME into $DB_NAME"
                        else
                            echo "  ✗ Failed to import $COLLECTION_NAME into $DB_NAME"
                        fi
                    fi
                done
            fi
        done
        
        echo "Database initialization completed!"
    else
        echo "No valid snapshot found to import from."
    fi
else
    echo "User databases already exist. Skipping initialization."
fi

# Shutdown the background MongoDB
echo "Shutting down background MongoDB..."
mongosh --eval "db.getSiblingDB('admin').shutdownServer()" &>/dev/null || true
sleep 2

# Start MongoDB in foreground (as the main process)
echo "Starting MongoDB in foreground..."
exec mongod --bind_ip_all
