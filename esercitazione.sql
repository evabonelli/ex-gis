CREATE EXTENSION postgis;
SELECT PostGIS_Version();

CREATE TABLE users (
	id SERIAL PRIMARY KEY,
	username VARCHAR(50) NOT NULL UNIQUE,
	posizione geometry(Point, 3003) NOT NULL
)

CREATE TABLE listings (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL,
    titolo VARCHAR(100) NOT NULL,
    prezzo NUMERIC(10,2) NOT NULL CHECK (prezzo >= 0),
    posizione geometry(POINT, 3003) NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_listings_users
        FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE CASCADE
)

CREATE TABLE areas (
    id SERIAL PRIMARY KEY,
    nome_area VARCHAR(100) NOT NULL,
    tipo_area VARCHAR(30) NOT NULL,
    geometria geometry(POLYGON, 3003) NOT NULL,
)

CREATE INDEX idx_users_posizione
ON users
USING GIST (posizione);

CREATE INDEX idx_listings_posizione
ON listings
USING GIST (posizione);

CREATE INDEX idx_areas_geometria
ON areas
USING GIST (geometria);

CREATE INDEX idx_listings_user_id
ON listings (user_id);

--POPOLAMENTO
INSERT INTO users (username, posizione)
SELECT 'user_' || i,
	ST_SetSRID(
		 ST_MakePoint(
               random() * (1600000 - 1200000) + 1200000,
               random() * (5200000 - 4600000) + 4600000
           ), 3003
	)
FROM generate_series(1, 500) AS s(i)


INSERT INTO areas (nome_area, tipo_area, geometria)
SELECT
    'Area_' || i AS nome_area,
    CASE WHEN i % 3 = 0 THEN 'quartiere'
         WHEN i % 3 = 1 THEN 'zona_consegna'
         ELSE 'comune'
    END AS tipo_area,
    --multipli di 3 = quartiere, multipli di 3 con resto 1 = zona_quartiere, altri  = comune
    ST_SetSRID(
        ST_MakePolygon(
            ST_MakeLine(ARRAY[
                ST_MakePoint(x, y),
                ST_MakePoint(x + 10000, y),
                ST_MakePoint(x + 10000, y + 10000),
                ST_MakePoint(x, y + 10000),
                ST_MakePoint(x, y)  -- chiusura poligono
            ])
        ), 3003
    ) AS geometria
FROM (
    SELECT
        i,
        random() * (1600000 - 1200000) + 1200000 AS x,
        random() * (5200000 - 4600000) + 4600000 AS y
    FROM generate_series(1, 30) AS s(i)
) AS base;


INSERT INTO listings (user_id, titolo, prezzo, posizione, created_at)
SELECT
    u.id AS user_id,
    'Annuncio_' || g.i AS titolo,
    (5 + random() * 9995)::numeric(10,2) AS prezzo,
    ST_SetSRID(
        ST_MakePoint(
            ST_XMin(a.geometria) + random() * (ST_XMax(a.geometria) - ST_XMin(a.geometria)),
            ST_YMin(a.geometria) + random() * (ST_YMax(a.geometria) - ST_YMin(a.geometria))
        ), 3003
    ) AS posizione,
    NOW() - floor(random() * 365) * interval '1 day' AS created_at
FROM generate_series(1,3000) AS g(i)
CROSS JOIN areas a -- distribuiti su tutte le aree
JOIN users u ON true
ORDER BY random()
LIMIT 3000;

--QUERY

--Trova tutti gli annunci entro 10 km dall’utente con ID = 3, ordinati per distanza crescente.
SELECT
    l.id,
    l.titolo,
    l.prezzo,
    l.user_id,
    ST_Distance(u.posizione, l.posizione) AS distanza_metri
FROM listings l
JOIN users u
    ON u.id = 3
WHERE ST_DWithin(u.posizione, l.posizione, 10000)
ORDER BY distanza_metri ASC

--Trova tutti gli annunci contenuti nell’area con ID = 5.
SELECT
    l.id, l.titolo, l.prezzo, l.user_id
FROM listings l
JOIN areas a ON a.id = 5
WHERE ST_Intersects(a.geometria, l.posizione);

--Restituisci tutti gli utenti appartenenti all’area con ID = 5.​
SELECT
    u.id,
    u.username,
    ST_AsText(u.posizione) AS posizione
FROM users u
JOIN areas a ON a.id = 5
WHERE ST_Intersects(a.geometria, u.posizione)

--BONUS: in una seconda query restituisci tutti gli utenti con annunci all’interno di quell’area.
SELECT DISTINCT
    u.id,
    u.username
FROM users u
JOIN listings l ON l.user_id = u.id
JOIN areas a ON a.id = 5
WHERE ST_Intersects(a.geometria, l.posizione)

--Per ogni area, restituisci solo gli annunci con prezzo superiore alla media globale.
SELECT
    a.id AS area_id,
    a.nome_area,
    l.id AS listing_id,
    l.titolo,
    l.prezzo,
    l.user_id,
    ST_AsText(l.posizione) AS posizione
FROM listings l
JOIN areas a
    ON ST_Intersects(a.geometria, l.posizione)
WHERE l.prezzo > (SELECT AVG(prezzo) FROM listings)  -- prezzo superiore alla media globale
ORDER BY a.id, l.prezzo DESC

-- Trova gli annunci:
-- ​ entro 5 km dal confine di una certa area
-- ​ non contenuti nell’area stessa
-- Annunci entro 5 km dal confine ma fuori dall'area
SELECT
    l.id AS listing_id,
    l.titolo,
    l.prezzo,
    l.user_id,
    ST_AsText(l.posizione) AS posizione
FROM listings l
JOIN areas a ON a.id = 5
WHERE ST_DWithin(l.posizione, a.geometria, 5000)  -- entro 5 km dall'area
  AND NOT ST_Contains(a.geometria, l.posizione);   -- nn dentro l'area

-- Riscrivi una query di distanza usando:
-- prima un filtro spaziale grossolano (bounding box)
-- poi un filtro metrico preciso
SELECT
    l.id AS listing_id,
    l.titolo,
    l.user_id,
    ST_AsText(l.posizione) AS posizione
FROM listings l
JOIN areas a ON a.id = 5
WHERE
    --bounding box 5000 m
    l.posizione && ST_Expand(a.geometria, 5000)
    --distanza ≤ 5000 m
    AND ST_DWithin(l.posizione, a.geometria, 5000)
ORDER BY ST_Distance(l.posizione, a.geometria);

--Trova i 10 annunci più vicini a un utente dato, sfruttando l’indice spaziale.
SELECT
    l.id AS listing_id,
    l.titolo,
    l.prezzo,
    l.user_id,
    ST_AsText(l.posizione) AS posizione,
    ST_Distance(l.posizione, u.posizione) AS distanza_m
FROM listings l
JOIN users u ON u.id = 3
--bounding box
WHERE l.posizione && ST_Expand(u.posizione, 50000)
ORDER BY l.posizione <-> u.posizione  -- operatore KNN, usa indice GiST
LIMIT 10;


