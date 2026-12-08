SET search_path TO bulatov_food, exts;

-- =====================================================================
-- 1. Триггеры проверки бизнес-правил (BR-7.3, BR-8.4, BR-9.1)
-- =====================================================================

CREATE OR REPLACE FUNCTION bulatov_food.check_order_structure_restaurant()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_rest uuid;
    v_prod_rest uuid;
BEGIN
    SELECT restaurant_id INTO v_order_rest
    FROM bulatov_food."order"
    WHERE order_id = NEW.order_id;

    SELECT restaurant_id INTO v_prod_rest
    FROM bulatov_food.product
    WHERE product_id = NEW.product_id;

    IF v_order_rest IS DISTINCT FROM v_prod_rest THEN
        RAISE EXCEPTION 'Блюдо % не принадлежит ресторану заказа % (BR-7.3)', NEW.product_id, NEW.order_id;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_structure_restaurant ON bulatov_food.order_structure;
CREATE TRIGGER trg_order_structure_restaurant
BEFORE INSERT OR UPDATE ON bulatov_food.order_structure
FOR EACH ROW
EXECUTE FUNCTION bulatov_food.check_order_structure_restaurant();


CREATE OR REPLACE FUNCTION bulatov_food.check_payment_amount()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_total numeric(12, 2);
BEGIN
    SELECT total_amount INTO v_total
    FROM bulatov_food."order"
    WHERE order_id = NEW.order_id;

    IF NEW.amount <> v_total THEN
        RAISE EXCEPTION 'Сумма оплаты (%) не совпадает с суммой заказа (%) (BR-8.4)', NEW.amount, v_total;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payment_amount ON bulatov_food.payment;
CREATE TRIGGER trg_payment_amount
BEFORE INSERT OR UPDATE ON bulatov_food.payment
FOR EACH ROW
EXECUTE FUNCTION bulatov_food.check_payment_amount();


CREATE OR REPLACE FUNCTION bulatov_food.check_review_entity()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.entity_type = 'блюдо' THEN
        IF NOT EXISTS (SELECT 1 FROM bulatov_food.product WHERE product_id = NEW.entity_id) THEN
            RAISE EXCEPTION 'Блюдо % не существует (BR-9.1)', NEW.entity_id;
        END IF;
    ELSIF NEW.entity_type = 'ресторан' THEN
        IF NOT EXISTS (SELECT 1 FROM bulatov_food.restaurant WHERE restaurant_id = NEW.entity_id) THEN
            RAISE EXCEPTION 'Ресторан % не существует (BR-9.1)', NEW.entity_id;
        END IF;
    ELSIF NEW.entity_type = 'заказ' THEN
        IF NOT EXISTS (SELECT 1 FROM bulatov_food."order" WHERE order_id = NEW.entity_id) THEN
            RAISE EXCEPTION 'Заказ % не существует (BR-9.1)', NEW.entity_id;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_review_entity ON bulatov_food.review;
CREATE TRIGGER trg_review_entity
BEFORE INSERT OR UPDATE ON bulatov_food.review
FOR EACH ROW
EXECUTE FUNCTION bulatov_food.check_review_entity();


-- =====================================================================
-- 2. FOOD-105: Триггер пересчёта рейтинга (rating_change)
-- =====================================================================

CREATE OR REPLACE FUNCTION bulatov_food.rating_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (OLD.entity_type <> NEW.entity_type OR OLD.entity_id <> NEW.entity_id)) THEN
        IF OLD.entity_type = 'блюдо' THEN
            UPDATE bulatov_food.product
            SET rating = (
                SELECT ROUND(AVG(r.rating), 2)
                FROM bulatov_food.review r
                WHERE r.entity_type = 'блюдо' AND r.entity_id = OLD.entity_id
            )
            WHERE product_id = OLD.entity_id;
        ELSIF OLD.entity_type = 'ресторан' THEN
            UPDATE bulatov_food.restaurant
            SET rating = (
                SELECT ROUND(AVG(r.rating), 2)
                FROM bulatov_food.review r
                WHERE r.entity_type = 'ресторан' AND r.entity_id = OLD.entity_id
            )
            WHERE restaurant_id = OLD.entity_id;
        END IF;
    END IF;

    IF TG_OP = 'INSERT' OR TG_OP = 'UPDATE' THEN
        IF NEW.entity_type = 'блюдо' THEN
            UPDATE bulatov_food.product
            SET rating = (
                SELECT ROUND(AVG(r.rating), 2)
                FROM bulatov_food.review r
                WHERE r.entity_type = 'блюдо' AND r.entity_id = NEW.entity_id
            )
            WHERE product_id = NEW.entity_id;
        ELSIF NEW.entity_type = 'ресторан' THEN
            UPDATE bulatov_food.restaurant
            SET rating = (
                SELECT ROUND(AVG(r.rating), 2)
                FROM bulatov_food.review r
                WHERE r.entity_type = 'ресторан' AND r.entity_id = NEW.entity_id
            )
            WHERE restaurant_id = NEW.entity_id;
        END IF;
    END IF;

    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_review_rating_change ON bulatov_food.review;
CREATE TRIGGER trg_review_rating_change
AFTER INSERT OR UPDATE OR DELETE ON bulatov_food.review
FOR EACH ROW
EXECUTE FUNCTION bulatov_food.rating_change();


-- =====================================================================
-- 3. FOOD-103: Удаление тестовых данных (erase_test_data)
-- =====================================================================

CREATE OR REPLACE PROCEDURE bulatov_food.erase_test_data()
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM bulatov_food.review;
    DELETE FROM bulatov_food.payment;
    DELETE FROM bulatov_food.order_structure;
    DELETE FROM bulatov_food."order";
    DELETE FROM bulatov_food.courier_pay;
    DELETE FROM bulatov_food.product;
    DELETE FROM bulatov_food.client_address;
    DELETE FROM bulatov_food.restaurant;
    DELETE FROM bulatov_food.client;
    DELETE FROM bulatov_food.courier;
    DELETE FROM bulatov_food.address;
    DELETE FROM bulatov_food.product_category;
END;
$$;


-- =====================================================================
-- 4. FOOD-104: Добавление блюда (add_product)
-- =====================================================================

CREATE OR REPLACE PROCEDURE bulatov_food.add_product(
    p_restaurant_id uuid,
    p_product_category_id uuid,
    p_name varchar(150),
    p_price numeric(10, 2),
    p_rating numeric(3, 2) DEFAULT NULL,
    p_status bulatov_food.product_status DEFAULT 'доступно',
    p_description text DEFAULT 'Без описания',
    p_photo_url text DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM bulatov_food.restaurant WHERE restaurant_id = p_restaurant_id
    ) THEN
        RAISE EXCEPTION 'Ресторан с ID % не найден', p_restaurant_id;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM bulatov_food.product_category WHERE product_category_id = p_product_category_id
    ) THEN
        RAISE EXCEPTION 'Категория блюд с ID % не найдена', p_product_category_id;
    END IF;

    IF p_name IS NULL OR trim(p_name) = '' THEN
        RAISE EXCEPTION 'Название блюда не может быть пустым';
    END IF;

    IF p_price IS NULL OR p_price < 0 THEN
        RAISE EXCEPTION 'Цена блюда не может быть отрицательной (передано: %)', p_price;
    END IF;

    IF p_rating IS NOT NULL AND (p_rating < 0 OR p_rating > 5) THEN
        RAISE EXCEPTION 'Рейтинг блюда должен быть от 0 до 5 (передано: %)', p_rating;
    END IF;

    IF p_description IS NULL OR trim(p_description) = '' THEN
        RAISE EXCEPTION 'Описание блюда не может быть пустым';
    END IF;

    INSERT INTO bulatov_food.product (
        product_id,
        product_name,
        product_category_id,
        price,
        restaurant_id,
        photo_url,
        rating,
        status,
        description
    )
    VALUES (
        exts.uuid_generate_v4(),
        p_name,
        p_product_category_id,
        p_price,
        p_restaurant_id,
        NULLIF(trim(p_photo_url), ''),
        p_rating,
        p_status,
        p_description
    );
END;
$$;


-- =====================================================================
-- 5. FOOD-106: Статистика по ресторанам (get_statistic)
-- =====================================================================

CREATE OR REPLACE FUNCTION bulatov_food.get_statistic()
RETURNS TABLE (
    restaurant_name varchar(150),
    best_product_name varchar(150),
    total_amount numeric,
    avg_amount numeric,
    best_user varchar(100)
)
LANGUAGE sql
STABLE
AS $$
    WITH delivered_orders AS MATERIALIZED (
        SELECT
            o.order_id,
            o.restaurant_id,
            o.client_id,
            o.total_amount
        FROM bulatov_food."order" o
        WHERE o.status = 'доставлен'
    ),
    rest_totals AS (
        SELECT
            d.restaurant_id,
            COALESCE(SUM(d.total_amount), 0) AS total_amount,
            COALESCE(ROUND(AVG(d.total_amount), 2), 0) AS avg_amount
        FROM delivered_orders d
        GROUP BY d.restaurant_id
    ),
    best_products AS (
        SELECT DISTINCT ON (d.restaurant_id)
            d.restaurant_id,
            p.product_name AS best_product_name
        FROM delivered_orders d
        JOIN bulatov_food.order_structure os ON os.order_id = d.order_id
        JOIN bulatov_food.product p ON p.product_id = os.product_id
        GROUP BY d.restaurant_id, p.product_id, p.product_name
        ORDER BY d.restaurant_id, SUM(os.quantity) DESC
    ),
    best_users AS (
        SELECT DISTINCT ON (d.restaurant_id)
            d.restaurant_id,
            c.login AS best_user
        FROM delivered_orders d
        JOIN bulatov_food.client c ON c.client_id = d.client_id
        GROUP BY d.restaurant_id, c.client_id, c.login
        ORDER BY d.restaurant_id, COUNT(d.order_id) DESC
    )
    SELECT
        r.restaurant_name,
        bp.best_product_name,
        COALESCE(rt.total_amount, 0) AS total_amount,
        COALESCE(rt.avg_amount, 0) AS avg_amount,
        bu.best_user
    FROM bulatov_food.restaurant r
    LEFT JOIN rest_totals rt ON rt.restaurant_id = r.restaurant_id
    LEFT JOIN best_products bp ON bp.restaurant_id = r.restaurant_id
    LEFT JOIN best_users bu ON bu.restaurant_id = r.restaurant_id;
$$;


-- =====================================================================
-- 6. FOOD-107: Зарплата курьеров (courier_salary)
-- =====================================================================

CREATE OR REPLACE PROCEDURE bulatov_food.courier_salary()
LANGUAGE plpgsql
AS $$
DECLARE
    v_year int := EXTRACT(YEAR FROM current_date)::int;
    v_month int := EXTRACT(MONTH FROM current_date)::int;
    r RECORD;
    v_pay numeric(12, 2);
    v_new_coeff numeric(2, 1);
BEGIN
    FOR r IN
        SELECT
            c.courier_id,
            c.status,
            c.coefficient,
            COUNT(o.order_id) AS delivered_cnt,
            COALESCE(SUM(o.commission), 0) AS comm_sum
        FROM bulatov_food.courier c
        LEFT JOIN bulatov_food."order" o
            ON o.courier_id = c.courier_id
           AND o.status = 'доставлен'
           AND EXTRACT(YEAR FROM o.order_timestamp) = v_year
           AND EXTRACT(MONTH FROM o.order_timestamp) = v_month
        GROUP BY c.courier_id, c.status, c.coefficient
    LOOP
        v_pay := ROUND(r.coefficient * r.comm_sum, 2);

        INSERT INTO bulatov_food.courier_pay (year, month, courier_id, amount, coefficient_used)
        VALUES (v_year, v_month, r.courier_id, v_pay, r.coefficient)
        ON CONFLICT (year, month, courier_id)
        DO UPDATE SET
            amount = EXCLUDED.amount,
            coefficient_used = EXCLUDED.coefficient_used;

        IF r.status <> 'уволен' THEN
            v_new_coeff := CASE
                WHEN r.delivered_cnt > 500 THEN 0.5
                WHEN r.delivered_cnt > 250 THEN 0.3
                WHEN r.delivered_cnt > 150 THEN 0.2
                ELSE 0.1
            END;

            UPDATE bulatov_food.courier
            SET coefficient = v_new_coeff
            WHERE courier_id = r.courier_id;
        END IF;
    END LOOP;
END;
$$;


-- =====================================================================
-- 7. FOOD-108: Представление how_much_money
-- =====================================================================

CREATE OR REPLACE VIEW bulatov_food.how_much_money AS
WITH RECURSIVE bounds AS (
    SELECT
        date_trunc('month', MIN(order_timestamp))::date AS min_m,
        date_trunc('month', MAX(order_timestamp))::date AS max_m
    FROM bulatov_food."order"
    WHERE status = 'доставлен'
),
months AS (
    SELECT min_m AS month_date
    FROM bounds
    WHERE min_m IS NOT NULL
    UNION ALL
    SELECT (m.month_date + interval '1 month')::date
    FROM months m
    JOIN bounds b ON m.month_date < b.max_m
),
monthly_orders AS (
    SELECT
        date_trunc('month', order_timestamp)::date AS month_date,
        COALESCE(SUM(order_amount), 0)::numeric AS sum_no_commission,
        COALESCE(SUM(total_amount), 0)::numeric AS sum_with_commission
    FROM bulatov_food."order"
    WHERE status = 'доставлен'
    GROUP BY date_trunc('month', order_timestamp)::date
),
monthly_pay AS (
    SELECT
        make_date(year, month, 1) AS month_date,
        COALESCE(SUM(amount), 0)::numeric AS courier_pay
    FROM bulatov_food.courier_pay
    GROUP BY year, month
),
base AS (
    SELECT
        m.month_date,
        to_char(m.month_date, 'YYYY-MM')::text AS year_month,
        COALESCE(mo.sum_no_commission, 0)::numeric AS sum_no_commission,
        COALESCE(mo.sum_with_commission, 0)::numeric AS sum_with_commission,
        (COALESCE(mo.sum_with_commission, 0) - COALESCE(mo.sum_no_commission, 0))::numeric AS commission,
        COALESCE(mp.courier_pay, 0)::numeric AS courier_pay
    FROM months m
    LEFT JOIN monthly_orders mo ON mo.month_date = m.month_date
    LEFT JOIN monthly_pay mp ON mp.month_date = m.month_date
)
SELECT
    year_month,
    sum_no_commission,
    sum_with_commission,
    commission,
    LAG(commission) OVER (ORDER BY month_date)::numeric AS prev_commission,
    (commission - LAG(commission) OVER (ORDER BY month_date))::numeric AS commission_diff,
    courier_pay,
    (commission - courier_pay)::numeric AS net_profit
FROM base
ORDER BY month_date;


-- =====================================================================
-- 8. FOOD-102: Генератор тестовых данных (insert_test_data)
-- =====================================================================

CREATE OR REPLACE PROCEDURE bulatov_food.insert_test_data(value int)
LANGUAGE plpgsql
AS $$
DECLARE
    i int;
    j int;
    v_id uuid;
    v_uid text;
    v_phone varchar(20);

    v_cat_ids uuid[] := '{}';
    v_courier_ids uuid[] := '{}';
    v_courier_statuses bulatov_food.courier_status[] := '{}';
    v_rest_addr_ids uuid[] := '{}';
    v_client_addr_ids uuid[] := '{}';
    v_rest_ids uuid[] := '{}';
    v_client_ids uuid[] := '{}';
    v_prod_ids uuid[] := '{}';
    v_prod_prices numeric(10, 2)[] := '{}';

    v_c_status bulatov_food.courier_status;
    v_r_status bulatov_food.restaurant_status;
    v_p_status bulatov_food.product_status;
    v_ord_status bulatov_food.order_status;
    v_pay_type bulatov_food.payment_type;
    v_rev_type bulatov_food.review_entity_type;

    v_hire date;
    v_dismiss date;
    v_start_h int;
    v_end_h int;
    v_addr_cnt int;
    v_price numeric(10, 2);

    v_r_idx int;
    v_c_idx int;
    v_cr_idx int;
    v_addr_id uuid;
    v_ord_id uuid;
    v_ord_ts timestamp;
    v_del_ts timestamp;
    v_items_cnt int;
    v_offset int;
    v_p_idx int;
    v_qty numeric(10, 3);
    v_add_qty numeric(10, 3);
    v_first_price numeric(10, 2);
    v_item_ids uuid[];
    v_item_qtys numeric(10, 3)[];
    v_order_amt numeric(12, 2);
    v_comm numeric(12, 2);
    v_total numeric(12, 2);
    v_rev_entity uuid;

    m_rec RECORD;
    v_year int;
    v_month int;
    v_del_cnt int;
    v_comm_sum numeric(12, 2);
    v_coeff numeric(2, 1);
    v_pay_amt numeric(12, 2);
BEGIN
    IF value IS NULL OR value <= 0 THEN
        RAISE EXCEPTION 'Параметр value должен быть больше 0';
    END IF;

    -- 1. Категории блюд (value * 1)
    FOR i IN 1..value LOOP
        v_id := exts.uuid_generate_v4();
        v_uid := replace(v_id::text, '-', '');
        INSERT INTO bulatov_food.product_category (product_category_id, product_category_name)
        VALUES (v_id, 'Категория_' || substr(v_uid, 1, 8));
        v_cat_ids := array_append(v_cat_ids, v_id);
    END LOOP;

    -- 2. Курьеры (value * 1), минимум один активный (BR-6.6)
    FOR i IN 1..value LOOP
        v_id := exts.uuid_generate_v4();
        v_uid := replace(v_id::text, '-', '');
        v_phone := '+7' || lpad((('x' || substr(md5(v_uid), 1, 8))::bit(32)::bigint & 2147483647)::text, 10, '0');

        IF i = 1 THEN
            v_c_status := 'свободен';
        ELSE
            v_c_status := (enum_range(NULL::bulatov_food.courier_status))[
                1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.courier_status)))::int
            ];
        END IF;

        v_hire := current_date - (60 + floor(random() * 115)::int);
        IF v_c_status = 'уволен' THEN
            v_dismiss := LEAST(current_date, v_hire + (1 + floor(random() * 55)::int));
        ELSE
            v_dismiss := NULL;
        END IF;

        INSERT INTO bulatov_food.courier (
            courier_id, fio, phone_number, status, hire_date, dismissal_date, coefficient
        )
        VALUES (
            v_id,
            'Курьер ' || substr(v_uid, 1, 8),
            v_phone,
            v_c_status,
            v_hire,
            v_dismiss,
            0.1
        );

        v_courier_ids := array_append(v_courier_ids, v_id);
        v_courier_statuses := array_append(v_courier_statuses, v_c_status);
    END LOOP;

    -- 3. Адреса (value * 5): первые value под рестораны, остальные value * 4 под клиентов
    FOR i IN 1..(value * 5) LOOP
        v_id := exts.uuid_generate_v4();
        v_uid := replace(v_id::text, '-', '');

        INSERT INTO bulatov_food.address (address_id, street, house_number, apartment_office)
        VALUES (
            v_id,
            'ул. Центральная_' || substr(v_uid, 1, 6),
            (1 + floor(random() * 150)::int)::text,
            CASE WHEN random() < 0.7 THEN (1 + floor(random() * 200)::int)::text ELSE NULL END
        );

        IF i <= value THEN
            v_rest_addr_ids := array_append(v_rest_addr_ids, v_id);
        ELSE
            v_client_addr_ids := array_append(v_client_addr_ids, v_id);
        END IF;
    END LOOP;

    -- 4. Рестораны (value * 1)
    FOR i IN 1..value LOOP
        v_id := exts.uuid_generate_v4();
        v_uid := replace(v_id::text, '-', '');
        v_start_h := 7 + floor(random() * 5)::int;
        v_end_h := 18 + floor(random() * 6)::int;
        v_r_status := (enum_range(NULL::bulatov_food.restaurant_status))[
            1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.restaurant_status)))::int
        ];

        INSERT INTO bulatov_food.restaurant (
            restaurant_id, restaurant_name, address_id, description,
            work_start, work_end, company_details, rating, status
        )
        VALUES (
            v_id,
            'Ресторан_' || substr(v_uid, 1, 8),
            v_rest_addr_ids[i],
            'Кухня и доставка ' || substr(v_uid, 1, 6),
            make_time(v_start_h, 0, 0),
            make_time(v_end_h, 0, 0),
            'ИНН ' || lpad((1000000000::bigint + floor(random() * 8999999999::bigint)::bigint)::text, 10, '0'),
            NULL,
            v_r_status
        );

        v_rest_ids := array_append(v_rest_ids, v_id);
    END LOOP;

    -- 5. Клиенты (value * 1) и их адреса (client_address)
    FOR i IN 1..value LOOP
        v_id := exts.uuid_generate_v4();
        v_uid := replace(v_id::text, '-', '');
        v_phone := '+7' || lpad((('x' || substr(md5(v_uid), 1, 8))::bit(32)::bigint & 2147483647)::text, 10, '0');

        INSERT INTO bulatov_food.client (client_id, login, password, phone_number)
        VALUES (
            v_id,
            'client_' || substr(v_uid, 1, 10),
            md5(random()::text || v_uid),
            v_phone
        );

        v_client_ids := array_append(v_client_ids, v_id);

        v_addr_cnt := 1 + floor(random() * 3)::int;
        FOR j IN 1..v_addr_cnt LOOP
            INSERT INTO bulatov_food.client_address (client_id, address_id)
            VALUES (v_id, v_client_addr_ids[(i - 1) * 4 + j]);
        END LOOP;
    END LOOP;

    -- 6. Блюда (value * 5): ровно по 5 блюд на каждый ресторан
    FOR i IN 1..value LOOP
        FOR j IN 1..5 LOOP
            v_id := exts.uuid_generate_v4();
            v_uid := replace(v_id::text, '-', '');
            v_price := round((350 + random() * 1150)::numeric, 2);
            v_p_status := (enum_range(NULL::bulatov_food.product_status))[
                1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.product_status)))::int
            ];

            INSERT INTO bulatov_food.product (
                product_id, product_name, product_category_id, price,
                restaurant_id, photo_url, rating, status, description
            )
            VALUES (
                v_id,
                'Блюдо_' || substr(v_uid, 1, 8),
                v_cat_ids[1 + floor(random() * value)::int],
                v_price,
                v_rest_ids[i],
                CASE WHEN random() < 0.6 THEN 'https://cdn.foodexpress.ru/products/' || substr(v_uid, 1, 10) || '.jpg' ELSE NULL END,
                NULL,
                v_p_status,
                'Свежее блюдо ' || substr(v_uid, 1, 6)
            );

            v_prod_ids := array_append(v_prod_ids, v_id);
            v_prod_prices := array_append(v_prod_prices, v_price);
        END LOOP;
    END LOOP;

    -- 7. Заказы (value * 5), состав заказов, оплаты (value * 5) и отзывы (value * 5)
    FOR i IN 1..(value * 5) LOOP
        v_ord_id := exts.uuid_generate_v4();
        v_uid := replace(v_ord_id::text, '-', '');

        v_r_idx := ((i - 1) % value) + 1;
        v_c_idx := 1 + floor(random() * value)::int;
        v_cr_idx := 1 + floor(random() * value)::int;
        v_addr_id := v_client_addr_ids[(v_c_idx - 1) * 4 + 1];

        -- Подбираем 1..4 уникальных блюда из ресторана v_r_idx и считаем сумму >= 950
        v_items_cnt := 1 + floor(random() * 4)::int;
        v_offset := floor(random() * 5)::int;
        v_item_ids := '{}';
        v_item_qtys := '{}';
        v_order_amt := 0;

        FOR j IN 1..v_items_cnt LOOP
            v_p_idx := (v_r_idx - 1) * 5 + ((v_offset + j - 1) % 5) + 1;
            v_qty := (1 + floor(random() * 3)::int)::numeric;
            IF j = 1 THEN
                v_first_price := v_prod_prices[v_p_idx];
            END IF;
            v_item_ids := array_append(v_item_ids, v_prod_ids[v_p_idx]);
            v_item_qtys := array_append(v_item_qtys, v_qty);
            v_order_amt := round(v_order_amt + v_prod_prices[v_p_idx] * v_qty, 2);
        END LOOP;

        IF v_order_amt < 950 THEN
            v_add_qty := ceil((950 - v_order_amt) / v_first_price);
            v_item_qtys[1] := v_item_qtys[1] + v_add_qty;
            v_order_amt := round(v_order_amt + v_add_qty * v_first_price, 2);
        END IF;

        v_comm := round(v_order_amt * 0.10, 2);
        v_total := round(v_order_amt + v_comm, 2);

        -- Гарантируем доставленные заказы у каждого ресторана
        IF i <= value * 3 THEN
            v_ord_status := 'доставлен';
        ELSE
            v_ord_status := (enum_range(NULL::bulatov_food.order_status))[
                1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.order_status)))::int
            ];
        END IF;

        -- Даты за последние 6 месяцев (часть обязательно в текущем месяце)
        IF i <= value THEN
            v_ord_ts := date_trunc('month', localtimestamp)
                + (random() * GREATEST(EXTRACT(EPOCH FROM (localtimestamp - date_trunc('month', localtimestamp))) - 7200, 0)) * interval '1 second';
        ELSE
            v_ord_ts := localtimestamp
                - ((1 + floor(random() * 175)::int) * interval '1 day')
                - (floor(random() * 600)::int * interval '1 minute');
        END IF;

        IF v_ord_status = 'доставлен' THEN
            v_del_ts := v_ord_ts + ((20 + floor(random() * 70)::int) * interval '1 minute');
        ELSE
            v_del_ts := NULL;
        END IF;

        INSERT INTO bulatov_food."order" (
            order_id, courier_id, client_id, address_id, restaurant_id,
            order_timestamp, delivery_timestamp, order_amount, commission,
            total_amount, status, pay_status, description
        )
        VALUES (
            v_ord_id,
            v_courier_ids[v_cr_idx],
            v_client_ids[v_c_idx],
            v_addr_id,
            v_rest_ids[v_r_idx],
            v_ord_ts,
            v_del_ts,
            v_order_amt,
            v_comm,
            v_total,
            v_ord_status,
            'оплачен',
            CASE WHEN random() < 0.4 THEN 'Позвонить у домофона' ELSE NULL END
        );

        -- Состав заказа
        FOR j IN 1..v_items_cnt LOOP
            INSERT INTO bulatov_food.order_structure (order_id, product_id, quantity)
            VALUES (v_ord_id, v_item_ids[j], v_item_qtys[j]);
        END LOOP;

        -- Оплата (ровно 1 успешная на заказ)
        v_pay_type := (enum_range(NULL::bulatov_food.payment_type))[
            1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.payment_type)))::int
        ];

        INSERT INTO bulatov_food.payment (
            payment_id, order_id, payment_type, amount,
            transaction_code, payment_timestamp, status
        )
        VALUES (
            exts.uuid_generate_v4(),
            v_ord_id,
            v_pay_type,
            v_total,
            'TXN-' || v_uid,
            v_ord_ts + interval '1 minute',
            'успех'
        );

        -- Отзыв (1 на заказ, рейтинги пересчитает триггер таблицы review)
        IF i = 1 THEN
            v_rev_type := 'блюдо';
        ELSIF i = 2 THEN
            v_rev_type := 'ресторан';
        ELSIF i = 3 THEN
            v_rev_type := 'заказ';
        ELSE
            v_rev_type := (enum_range(NULL::bulatov_food.review_entity_type))[
                1 + floor(random() * cardinality(enum_range(NULL::bulatov_food.review_entity_type)))::int
            ];
        END IF;

        IF v_rev_type = 'блюдо' THEN
            v_rev_entity := v_item_ids[1];
        ELSIF v_rev_type = 'ресторан' THEN
            v_rev_entity := v_rest_ids[v_r_idx];
        ELSE
            v_rev_entity := v_ord_id;
        END IF;

        INSERT INTO bulatov_food.review (
            review_id, client_id, review_timestamp, entity_id,
            entity_type, order_id, description, photo_url, rating
        )
        VALUES (
            exts.uuid_generate_v4(),
            v_client_ids[v_c_idx],
            v_ord_ts + interval '2 hours',
            v_rev_entity,
            v_rev_type,
            v_ord_id,
            'Отзыв по заказу ' || substr(v_uid, 1, 6),
            CASE WHEN random() < 0.4 THEN 'https://cdn.foodexpress.ru/reviews/' || substr(v_uid, 1, 10) || '.jpg' ELSE NULL END,
            (1 + floor(random() * 5)::int)::numeric(3, 2)
        );
    END LOOP;

    -- 8. История выплат курьерам за последние 6 месяцев (BR-10.2)
    FOR i IN 1..value LOOP
        v_coeff := 0.1;

        FOR m_rec IN
            SELECT m
            FROM generate_series(
                date_trunc('month', current_date - interval '5 months'),
                date_trunc('month', current_date),
                interval '1 month'
            ) AS m
            ORDER BY m
        LOOP
            v_year := EXTRACT(YEAR FROM m_rec.m)::int;
            v_month := EXTRACT(MONTH FROM m_rec.m)::int;

            SELECT COUNT(*), COALESCE(SUM(o.commission), 0)
            INTO v_del_cnt, v_comm_sum
            FROM bulatov_food."order" o
            WHERE o.courier_id = v_courier_ids[i]
              AND o.status = 'доставлен'
              AND EXTRACT(YEAR FROM o.order_timestamp) = v_year
              AND EXTRACT(MONTH FROM o.order_timestamp) = v_month;

            v_pay_amt := ROUND(v_coeff * v_comm_sum, 2);

            INSERT INTO bulatov_food.courier_pay (year, month, courier_id, amount, coefficient_used)
            VALUES (v_year, v_month, v_courier_ids[i], v_pay_amt, v_coeff);

            IF v_courier_statuses[i] <> 'уволен' THEN
                v_coeff := CASE
                    WHEN v_del_cnt > 500 THEN 0.5
                    WHEN v_del_cnt > 250 THEN 0.3
                    WHEN v_del_cnt > 150 THEN 0.2
                    ELSE 0.1
                END;
            END IF;
        END LOOP;

        UPDATE bulatov_food.courier
        SET coefficient = v_coeff
        WHERE courier_id = v_courier_ids[i];
    END LOOP;
END;
$$;
