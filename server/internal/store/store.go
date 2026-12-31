package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"github.com/YINGTONG321/waymark/server/internal/crypto"
	_ "modernc.org/sqlite"
)

const (
	RoleLeader   = "leader"
	RoleCoLeader = "co_leader"
	RoleMember   = "member"

	RetentionOff = "off"
	Retention24h = "24h"
	Retention7d  = "7d"
)

var (
	ErrAlreadyBootstrapped = errors.New("server is already bootstrapped")
	ErrNotBootstrapped     = errors.New("server is not bootstrapped yet")
	ErrInvalidToken        = errors.New("invalid or expired token")
	ErrNotFound            = errors.New("not found")
	ErrForbidden           = errors.New("forbidden")
	ErrConflict            = errors.New("conflict")
	ErrBadInput            = errors.New("invalid input")
)

type Store struct {
	db *sql.DB
}

type FamilyMeta struct {
	Bootstrapped   bool
	CurrentEpoch   int
	Retention      string
	RecoveryPubKey string
	RecoveryBlob   string
}

type Member struct {
	ID                string  `json:"id"`
	Role              string  `json:"role"`
	Ed25519Pub        string  `json:"ed25519Pub"`
	X25519Pub         string  `json:"x25519Pub"`
	ProfileBlob       string  `json:"profileBlob"`
	ProfileEpoch      int     `json:"profileEpoch"`
	LocationBlob      *string `json:"locationBlob,omitempty"`
	LocationEpoch     *int    `json:"locationEpoch,omitempty"`
	LocationUpdatedAt *int64  `json:"locationUpdatedAt,omitempty"`
	Revoked           bool    `json:"-"`
}

type WrappedKey struct {
	Epoch int    `json:"epoch"`
	Blob  string `json:"blob"`
}

type SharedPlace struct {
	ID        string `json:"id"`
	Blob      string `json:"blob"`
	KeyEpoch  int    `json:"keyEpoch"`
	UpdatedAt int64  `json:"updatedAt"`
}

type HistoryPoint struct {
	Blob       string `json:"blob"`
	KeyEpoch   int    `json:"keyEpoch"`
	RecordedAt int64  `json:"recordedAt"`
}

type FamilyState struct {
	Epoch        int           `json:"epoch"`
	Retention    string        `json:"retention"`
	Members      []Member      `json:"members"`
	SharedPlaces []SharedPlace `json:"sharedPlaces"`
	WrappedKey   *WrappedKey   `json:"wrappedKey,omitempty"`
}

func Open(dbPath string) (*Store, error) {
	if dbPath != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(dbPath), 0o700); err != nil {
			return nil, fmt.Errorf("create db dir: %w", err)
		}
	}

	db, err := sql.Open("sqlite", dbPath)
	if err != nil {
		return nil, fmt.Errorf("open sqlite: %w", err)
	}
	db.SetMaxOpenConns(1)

	s := &Store{db: db}
	if err := s.migrate(); err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) migrate() error {
	stmts := []string{
		`PRAGMA journal_mode=WAL;`,
		`PRAGMA busy_timeout=5000;`,
		`PRAGMA foreign_keys=ON;`,
		`CREATE TABLE IF NOT EXISTS family_meta (
			id INTEGER PRIMARY KEY CHECK (id = 1),
			bootstrapped INTEGER NOT NULL DEFAULT 0,
			bootstrap_token_hash TEXT,
			current_epoch INTEGER NOT NULL DEFAULT 1,
			retention TEXT NOT NULL DEFAULT 'off',
			recovery_pub_key TEXT,
			recovery_blob TEXT,
			updated_at INTEGER NOT NULL
		);`,
		`INSERT OR IGNORE INTO family_meta (id, bootstrapped, current_epoch, retention, updated_at)
		 VALUES (1, 0, 1, 'off', strftime('%s','now'));`,
		`CREATE TABLE IF NOT EXISTS members (
			id TEXT PRIMARY KEY,
			role TEXT NOT NULL,
			ed25519_pub TEXT NOT NULL UNIQUE,
			x25519_pub TEXT NOT NULL,
			profile_blob TEXT NOT NULL,
			profile_epoch INTEGER NOT NULL,
			location_blob TEXT,
			location_epoch INTEGER,
			location_updated_at INTEGER,
			wrapped_key_blob TEXT,
			wrapped_key_epoch INTEGER,
			revoked INTEGER NOT NULL DEFAULT 0,
			created_at INTEGER NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS location_history (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
			blob TEXT NOT NULL,
			key_epoch INTEGER NOT NULL,
			recorded_at INTEGER NOT NULL,
			expires_at INTEGER NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_history_member_time ON location_history(member_id, recorded_at);`,
		`CREATE INDEX IF NOT EXISTS idx_history_expires ON location_history(expires_at);`,
		`CREATE TABLE IF NOT EXISTS invites (
			token_hash TEXT PRIMARY KEY,
			created_by TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
			expires_at INTEGER NOT NULL,
			used INTEGER NOT NULL DEFAULT 0
		);`,
		`CREATE TABLE IF NOT EXISTS shared_places (
			id TEXT PRIMARY KEY,
			blob TEXT NOT NULL,
			key_epoch INTEGER NOT NULL,
			updated_at INTEGER NOT NULL
		);`,
	}

	for _, stmt := range stmts {
		if _, err := s.db.Exec(stmt); err != nil {
			return fmt.Errorf("migrate (%s): %w", stmt[:min(40, len(stmt))], err)
		}
	}
	return nil
}

// EnsureBootstrapToken generates and persists a fresh one-time bootstrap token if the server is not yet bootstrapped.
func (s *Store) EnsureBootstrapToken(ctx context.Context) (string, bool, error) {
	var bootstrapped int
	err := s.db.QueryRowContext(ctx, `SELECT bootstrapped FROM family_meta WHERE id = 1`).Scan(&bootstrapped)
	if err != nil {
		return "", false, err
	}
	if bootstrapped == 1 {
		return "", true, nil
	}

	token, err := crypto.RandomHex(24)
	if err != nil {
		return "", false, err
	}
	tokenHash := crypto.SHA256Hex([]byte(token))

	_, err = s.db.ExecContext(ctx,
		`UPDATE family_meta SET bootstrap_token_hash = ?, updated_at = ? WHERE id = 1 AND bootstrapped = 0`,
		tokenHash, time.Now().Unix(),
	)
	if err != nil {
		return "", false, err
	}
	return token, false, nil
}

func (s *Store) GetMeta(ctx context.Context) (FamilyMeta, error) {
	var m FamilyMeta
	var bootstrapped int
	var recPub, recBlob sql.NullString
	err := s.db.QueryRowContext(ctx,
		`SELECT bootstrapped, current_epoch, retention, recovery_pub_key, recovery_blob FROM family_meta WHERE id = 1`,
	).Scan(&bootstrapped, &m.CurrentEpoch, &m.Retention, &recPub, &recBlob)
	if err != nil {
		return m, err
	}
	m.Bootstrapped = bootstrapped == 1
	m.RecoveryPubKey = recPub.String
	m.RecoveryBlob = recBlob.String
	return m, nil
}

func (s *Store) Bootstrap(
	ctx context.Context,
	token string,
	ed25519Pub string,
	x25519Pub string,
	recoveryPubKey string,
	recoveryBlob string,
	profileBlob string,
) (Member, int, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Member{}, 0, err
	}
	defer func() { _ = tx.Rollback() }()

	var bootstrapped int
	var expectedHash sql.NullString
	if err := tx.QueryRowContext(ctx,
		`SELECT bootstrapped, bootstrap_token_hash FROM family_meta WHERE id = 1`,
	).Scan(&bootstrapped, &expectedHash); err != nil {
		return Member{}, 0, err
	}
	if bootstrapped == 1 {
		return Member{}, 0, ErrAlreadyBootstrapped
	}
	if !expectedHash.Valid || !crypto.ConstantTimeHexEqual(expectedHash.String, crypto.SHA256Hex([]byte(token))) {
		return Member{}, 0, ErrInvalidToken
	}

	memberID, err := crypto.NewUUID()
	if err != nil {
		return Member{}, 0, err
	}
	now := time.Now().Unix()

	if _, err := tx.ExecContext(ctx,
		`INSERT INTO members (id, role, ed25519_pub, x25519_pub, profile_blob, profile_epoch, created_at)
		 VALUES (?, ?, ?, ?, ?, 1, ?)`,
		memberID, RoleLeader, ed25519Pub, x25519Pub, profileBlob, now,
	); err != nil {
		return Member{}, 0, err
	}

	if _, err := tx.ExecContext(ctx,
		`UPDATE family_meta
		 SET bootstrapped = 1, bootstrap_token_hash = NULL, current_epoch = 1,
		     recovery_pub_key = ?, recovery_blob = ?, updated_at = ?
		 WHERE id = 1`,
		recoveryPubKey, recoveryBlob, now,
	); err != nil {
		return Member{}, 0, err
	}

	if err := tx.Commit(); err != nil {
		return Member{}, 0, err
	}

	return Member{
		ID:           memberID,
		Role:         RoleLeader,
		Ed25519Pub:   ed25519Pub,
		X25519Pub:    x25519Pub,
		ProfileBlob:  profileBlob,
		ProfileEpoch: 1,
	}, 1, nil
}

// ClaimRecovery replaces the Leader's device keys after Recovery Key verification.
func (s *Store) ClaimRecovery(
	ctx context.Context,
	newEd25519Pub string,
	newX25519Pub string,
	newProfileBlob string,
) (memberID string, epoch int, recoveryBlob string, err error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", 0, "", err
	}
	defer func() { _ = tx.Rollback() }()

	var bootstrapped int
	var recBlob sql.NullString
	if err := tx.QueryRowContext(ctx,
		`SELECT bootstrapped, current_epoch, recovery_blob FROM family_meta WHERE id = 1`,
	).Scan(&bootstrapped, &epoch, &recBlob); err != nil {
		return "", 0, "", err
	}
	if bootstrapped == 0 {
		return "", 0, "", ErrNotBootstrapped
	}

	if err := tx.QueryRowContext(ctx,
		`SELECT id FROM members WHERE role = ? AND revoked = 0 LIMIT 1`, RoleLeader,
	).Scan(&memberID); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return "", 0, "", ErrNotFound
		}
		return "", 0, "", err
	}

	if newProfileBlob != "" {
		_, err = tx.ExecContext(ctx,
			`UPDATE members SET ed25519_pub = ?, x25519_pub = ?, profile_blob = ?, profile_epoch = ? WHERE id = ?`,
			newEd25519Pub, newX25519Pub, newProfileBlob, epoch, memberID,
		)
	} else {
		_, err = tx.ExecContext(ctx,
			`UPDATE members SET ed25519_pub = ?, x25519_pub = ? WHERE id = ?`,
			newEd25519Pub, newX25519Pub, memberID,
		)
	}
	if err != nil {
		return "", 0, "", err
	}

	if err := tx.Commit(); err != nil {
		return "", 0, "", err
	}
	return memberID, epoch, recBlob.String, nil
}

func (s *Store) GetActiveMember(ctx context.Context, memberID string) (Member, error) {
	var m Member
	var locBlob sql.NullString
	var locEpoch, locUpdated sql.NullInt64
	err := s.db.QueryRowContext(ctx,
		`SELECT id, role, ed25519_pub, x25519_pub, profile_blob, profile_epoch,
		        location_blob, location_epoch, location_updated_at
		 FROM members WHERE id = ? AND revoked = 0`, memberID,
	).Scan(
		&m.ID, &m.Role, &m.Ed25519Pub, &m.X25519Pub, &m.ProfileBlob, &m.ProfileEpoch,
		&locBlob, &locEpoch, &locUpdated,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return m, ErrNotFound
		}
		return m, err
	}
	if locBlob.Valid {
		v := locBlob.String
		m.LocationBlob = &v
	}
	if locEpoch.Valid {
		v := int(locEpoch.Int64)
		m.LocationEpoch = &v
	}
	if locUpdated.Valid {
		v := locUpdated.Int64
		m.LocationUpdatedAt = &v
	}
	return m, nil
}

func (s *Store) CreateInvite(ctx context.Context, createdBy string, ttl time.Duration) (token string, expiresAt int64, epoch int, err error) {
	token, err = crypto.RandomHex(24)
	if err != nil {
		return "", 0, 0, err
	}
	tokenHash := crypto.SHA256Hex([]byte(token))
	expiresAt = time.Now().Add(ttl).Unix()

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", 0, 0, err
	}
	defer func() { _ = tx.Rollback() }()

	if err := tx.QueryRowContext(ctx, `SELECT current_epoch FROM family_meta WHERE id = 1`).Scan(&epoch); err != nil {
		return "", 0, 0, err
	}
	if _, err := tx.ExecContext(ctx,
		`INSERT INTO invites (token_hash, created_by, expires_at, used) VALUES (?, ?, ?, 0)`,
		tokenHash, createdBy, expiresAt,
	); err != nil {
		return "", 0, 0, err
	}
	if err := tx.Commit(); err != nil {
		return "", 0, 0, err
	}
	return token, expiresAt, epoch, nil
}

func (s *Store) RedeemInviteAndJoin(
	ctx context.Context,
	token string,
	ed25519Pub string,
	x25519Pub string,
	profileBlob string,
	profileEpoch int,
) (Member, int, error) {
	tokenHash := crypto.SHA256Hex([]byte(token))
	now := time.Now().Unix()

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Member{}, 0, err
	}
	defer func() { _ = tx.Rollback() }()

	var expiresAt int64
	var used int
	err = tx.QueryRowContext(ctx,
		`SELECT expires_at, used FROM invites WHERE token_hash = ?`, tokenHash,
	).Scan(&expiresAt, &used)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Member{}, 0, ErrInvalidToken
		}
		return Member{}, 0, err
	}
	if used != 0 || now > expiresAt {
		return Member{}, 0, ErrInvalidToken
	}

	var epoch int
	if err := tx.QueryRowContext(ctx, `SELECT current_epoch FROM family_meta WHERE id = 1`).Scan(&epoch); err != nil {
		return Member{}, 0, err
	}
	if profileEpoch <= 0 {
		profileEpoch = epoch
	}

	res, err := tx.ExecContext(ctx,
		`UPDATE invites SET used = 1 WHERE token_hash = ? AND used = 0`, tokenHash,
	)
	if err != nil {
		return Member{}, 0, err
	}
	affected, _ := res.RowsAffected()
	if affected != 1 {
		return Member{}, 0, ErrInvalidToken
	}

	memberID, err := crypto.NewUUID()
	if err != nil {
		return Member{}, 0, err
	}

	if _, err := tx.ExecContext(ctx,
		`INSERT INTO members (id, role, ed25519_pub, x25519_pub, profile_blob, profile_epoch, created_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		memberID, RoleMember, ed25519Pub, x25519Pub, profileBlob, profileEpoch, now,
	); err != nil {
		return Member{}, 0, err
	}

	if err := tx.Commit(); err != nil {
		return Member{}, 0, err
	}

	return Member{
		ID:           memberID,
		Role:         RoleMember,
		Ed25519Pub:   ed25519Pub,
		X25519Pub:    x25519Pub,
		ProfileBlob:  profileBlob,
		ProfileEpoch: profileEpoch,
	}, epoch, nil
}

func (s *Store) GetFamilyState(ctx context.Context, requesterID string) (FamilyState, error) {
	var state FamilyState
	if err := s.db.QueryRowContext(ctx,
		`SELECT current_epoch, retention FROM family_meta WHERE id = 1`,
	).Scan(&state.Epoch, &state.Retention); err != nil {
		return state, err
	}

	rows, err := s.db.QueryContext(ctx,
		`SELECT id, role, ed25519_pub, x25519_pub, profile_blob, profile_epoch,
		        location_blob, location_epoch, location_updated_at,
		        wrapped_key_blob, wrapped_key_epoch
		 FROM members WHERE revoked = 0 ORDER BY created_at ASC`,
	)
	if err != nil {
		return state, err
	}
	defer func() { _ = rows.Close() }()

	state.Members = []Member{}
	for rows.Next() {
		var m Member
		var locBlob, wkBlob sql.NullString
		var locEpoch, locUpdated, wkEpoch sql.NullInt64
		if err := rows.Scan(
			&m.ID, &m.Role, &m.Ed25519Pub, &m.X25519Pub, &m.ProfileBlob, &m.ProfileEpoch,
			&locBlob, &locEpoch, &locUpdated, &wkBlob, &wkEpoch,
		); err != nil {
			return state, err
		}
		if locBlob.Valid {
			v := locBlob.String
			m.LocationBlob = &v
		}
		if locEpoch.Valid {
			v := int(locEpoch.Int64)
			m.LocationEpoch = &v
		}
		if locUpdated.Valid {
			v := locUpdated.Int64
			m.LocationUpdatedAt = &v
		}
		if m.ID == requesterID && wkBlob.Valid && wkEpoch.Valid {
			state.WrappedKey = &WrappedKey{
				Epoch: int(wkEpoch.Int64),
				Blob:  wkBlob.String,
			}
		}
		state.Members = append(state.Members, m)
	}
	if err := rows.Err(); err != nil {
		return state, err
	}

	placeRows, err := s.db.QueryContext(ctx,
		`SELECT id, blob, key_epoch, updated_at FROM shared_places ORDER BY updated_at ASC`,
	)
	if err != nil {
		return state, err
	}
	defer func() { _ = placeRows.Close() }()

	state.SharedPlaces = []SharedPlace{}
	for placeRows.Next() {
		var p SharedPlace
		if err := placeRows.Scan(&p.ID, &p.Blob, &p.KeyEpoch, &p.UpdatedAt); err != nil {
			return state, err
		}
		state.SharedPlaces = append(state.SharedPlaces, p)
	}
	return state, placeRows.Err()
}

func (s *Store) UpdateRetention(ctx context.Context, retention string) error {
	switch retention {
	case RetentionOff, Retention24h, Retention7d:
	default:
		return ErrBadInput
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx,
		`UPDATE family_meta SET retention = ?, updated_at = ? WHERE id = 1`,
		retention, time.Now().Unix(),
	); err != nil {
		return err
	}
	if retention == RetentionOff {
		if _, err := tx.ExecContext(ctx, `DELETE FROM location_history`); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) UpsertLocation(ctx context.Context, memberID, blob string, keyEpoch int, now time.Time) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	var retention string
	var currentEpoch int
	if err := tx.QueryRowContext(ctx,
		`SELECT retention, current_epoch FROM family_meta WHERE id = 1`,
	).Scan(&retention, &currentEpoch); err != nil {
		return err
	}
	if keyEpoch != currentEpoch {
		return ErrConflict
	}

	ts := now.Unix()
	if _, err := tx.ExecContext(ctx,
		`UPDATE members SET location_blob = ?, location_epoch = ?, location_updated_at = ?
		 WHERE id = ? AND revoked = 0`,
		blob, keyEpoch, ts, memberID,
	); err != nil {
		return err
	}

	var ttl time.Duration
	switch retention {
	case Retention24h:
		ttl = 24 * time.Hour
	case Retention7d:
		ttl = 7 * 24 * time.Hour
	}
	if ttl > 0 {
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO location_history (member_id, blob, key_epoch, recorded_at, expires_at)
			 VALUES (?, ?, ?, ?, ?)`,
			memberID, blob, keyEpoch, ts, now.Add(ttl).Unix(),
		); err != nil {
			return err
		}
	}

	return tx.Commit()
}

func (s *Store) GetMemberHistory(ctx context.Context, memberID string, now time.Time) ([]HistoryPoint, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT blob, key_epoch, recorded_at
		 FROM location_history
		 WHERE member_id = ? AND expires_at > ?
		 ORDER BY recorded_at ASC
		 LIMIT 2000`,
		memberID, now.Unix(),
	)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()

	points := []HistoryPoint{}
	for rows.Next() {
		var p HistoryPoint
		if err := rows.Scan(&p.Blob, &p.KeyEpoch, &p.RecordedAt); err != nil {
			return nil, err
		}
		points = append(points, p)
	}
	return points, rows.Err()
}

func (s *Store) PruneExpired(ctx context.Context, now time.Time) error {
	ts := now.Unix()
	if _, err := s.db.ExecContext(ctx, `DELETE FROM location_history WHERE expires_at <= ?`, ts); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `DELETE FROM invites WHERE expires_at <= ? OR used = 1`, ts)
	return err
}

func (s *Store) UpdateProfile(ctx context.Context, memberID, blob string, keyEpoch int) error {
	_, err := s.db.ExecContext(ctx,
		`UPDATE members SET profile_blob = ?, profile_epoch = ? WHERE id = ? AND revoked = 0`,
		blob, keyEpoch, memberID,
	)
	return err
}

func (s *Store) UpsertPlace(ctx context.Context, placeID, blob string, keyEpoch int) error {
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO shared_places (id, blob, key_epoch, updated_at)
		 VALUES (?, ?, ?, ?)
		 ON CONFLICT(id) DO UPDATE SET blob = excluded.blob, key_epoch = excluded.key_epoch, updated_at = excluded.updated_at`,
		placeID, blob, keyEpoch, time.Now().Unix(),
	)
	return err
}

func (s *Store) DeletePlace(ctx context.Context, placeID string) error {
	res, err := s.db.ExecContext(ctx, `DELETE FROM shared_places WHERE id = ?`, placeID)
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) UpdateMemberRole(ctx context.Context, targetID, newRole string) error {
	if newRole != RoleCoLeader && newRole != RoleMember {
		return ErrBadInput
	}
	res, err := s.db.ExecContext(ctx,
		`UPDATE members SET role = ? WHERE id = ? AND revoked = 0 AND role != ?`,
		newRole, targetID, RoleLeader,
	)
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) RotateKey(
	ctx context.Context,
	actorRole string,
	removeMemberID string,
	newEpoch int,
	wrappedKeys map[string]string,
	newRecoveryBlob *string,
	reencryptedPlaces map[string]string,
) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	var currentEpoch int
	if err := tx.QueryRowContext(ctx, `SELECT current_epoch FROM family_meta WHERE id = 1`).Scan(&currentEpoch); err != nil {
		return err
	}
	if newEpoch != currentEpoch+1 {
		return ErrConflict
	}

	if removeMemberID != "" {
		var targetRole string
		err := tx.QueryRowContext(ctx,
			`SELECT role FROM members WHERE id = ? AND revoked = 0`, removeMemberID,
		).Scan(&targetRole)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrNotFound
			}
			return err
		}
		if targetRole == RoleLeader {
			return ErrForbidden
		}
		if actorRole == RoleCoLeader && targetRole == RoleCoLeader {
			return ErrForbidden
		}

		if _, err := tx.ExecContext(ctx,
			`UPDATE members
			 SET revoked = 1, location_blob = NULL, wrapped_key_blob = NULL, wrapped_key_epoch = NULL
			 WHERE id = ?`, removeMemberID,
		); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM location_history WHERE member_id = ?`, removeMemberID); err != nil {
			return err
		}
	}

	for memberID, blob := range wrappedKeys {
		if _, err := tx.ExecContext(ctx,
			`UPDATE members SET wrapped_key_blob = ?, wrapped_key_epoch = ? WHERE id = ? AND revoked = 0`,
			blob, newEpoch, memberID,
		); err != nil {
			return err
		}
	}

	now := time.Now().Unix()
	for placeID, blob := range reencryptedPlaces {
		if _, err := tx.ExecContext(ctx,
			`UPDATE shared_places SET blob = ?, key_epoch = ?, updated_at = ? WHERE id = ?`,
			blob, newEpoch, now, placeID,
		); err != nil {
			return err
		}
	}

	if newRecoveryBlob != nil && *newRecoveryBlob != "" {
		if _, err := tx.ExecContext(ctx,
			`UPDATE family_meta SET current_epoch = ?, recovery_blob = ?, updated_at = ? WHERE id = 1`,
			newEpoch, *newRecoveryBlob, now,
		); err != nil {
			return err
		}
	} else {
		if _, err := tx.ExecContext(ctx,
			`UPDATE family_meta SET current_epoch = ?, updated_at = ? WHERE id = 1`,
			newEpoch, now,
		); err != nil {
			return err
		}
	}

	return tx.Commit()
}
