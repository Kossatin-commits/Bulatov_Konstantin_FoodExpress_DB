CREATE SCHEMA IF NOT EXISTS bulatov_food;
SET search_path TO bulatov_food, exts;

-- Enum-типы по бизнес-правилам
CREATE TYPE restaurant_status AS ENUM ('активен', 'неактивен');
CREATE TYPE product_status AS ENUM ('доступно', 'нет_в_наличии', 'архив');
CREATE TYPE courier_status AS ENUM ('свободен', 'занят', 'на_доставке', 'уволен');
CREATE TYPE order_status AS ENUM ('создан', 'готовится', 'в_доставке', 'доставлен', 'отменён');
CREATE TYPE order_pay_status AS ENUM ('ожидает', 'оплачен', 'ошибка');
CREATE TYPE payment_status AS ENUM ('успех', 'ошибка', 'в_обработке');
CREATE TYPE payment_type AS ENUM ('карта', 'наличные', 'безнал');
CREATE TYPE review_entity_type AS ENUM ('блюдо', 'ресторан', 'заказ');

-- 1. Клиенты
CREATE TABLE client (
    client_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    login varchar(100) NOT NULL UNIQUE CHECK (trim(login) <> ''),
    password varchar(32) NOT NULL CHECK (length(password) = 32),
    phone_number varchar(20) NOT NULL UNIQUE CHECK (trim(phone_number) <> '')
);

-- 2. Адреса
CREATE TABLE address (
    address_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    street varchar(150) NOT NULL CHECK (trim(street) <> ''),
    house_number varchar(20) NOT NULL CHECK (trim(house_number) <> ''),
    apartment_office varchar(20) CHECK (apartment_office IS NULL OR trim(apartment_office) <> '')
);

-- 3. Связь клиентов и адресов
CREATE TABLE client_address (
    client_id uuid NOT NULL REFERENCES client(client_id),
    address_id uuid NOT NULL REFERENCES address(address_id),
    PRIMARY KEY (client_id, address_id)
);

-- 4. Рестораны
CREATE TABLE restaurant (
    restaurant_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    restaurant_name varchar(150) NOT NULL CHECK (trim(restaurant_name) <> ''),
    address_id uuid NOT NULL UNIQUE REFERENCES address(address_id),
    description text NOT NULL CHECK (trim(description) <> ''),
    work_start time NOT NULL,
    work_end time NOT NULL,
    company_details text NOT NULL CHECK (trim(company_details) <> ''),
    rating numeric(3, 2) CHECK (rating IS NULL OR (rating >= 0 AND rating <= 5)),
    status restaurant_status NOT NULL DEFAULT 'активен',
    CONSTRAINT chk_restaurant_work_time CHECK (work_end > work_start)
);

-- 5. Курьеры
CREATE TABLE courier (
    courier_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    fio varchar(150) NOT NULL CHECK (trim(fio) <> ''),
    phone_number varchar(20) NOT NULL UNIQUE CHECK (trim(phone_number) <> ''),
    status courier_status NOT NULL DEFAULT 'свободен',
    hire_date date NOT NULL,
    dismissal_date date,
    coefficient numeric(2, 1) NOT NULL DEFAULT 0.1 CHECK (coefficient BETWEEN 0.1 AND 0.5),
    CONSTRAINT chk_courier_dates CHECK (dismissal_date IS NULL OR dismissal_date >= hire_date),
    CONSTRAINT chk_courier_dismissal CHECK (status <> 'уволен' OR dismissal_date IS NOT NULL)
);

-- 6. Выплаты курьерам
CREATE TABLE courier_pay (
    year int NOT NULL CHECK (year BETWEEN 2000 AND 2100),
    month int NOT NULL CHECK (month BETWEEN 1 AND 12),
    courier_id uuid NOT NULL REFERENCES courier(courier_id),
    amount numeric(12, 2) NOT NULL CHECK (amount >= 0),
    coefficient_used numeric(2, 1) NOT NULL CHECK (coefficient_used BETWEEN 0.1 AND 0.5),
    PRIMARY KEY (year, month, courier_id)
);

-- 7. Категории блюд
CREATE TABLE product_category (
    product_category_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    product_category_name varchar(100) NOT NULL UNIQUE CHECK (trim(product_category_name) <> '')
);

-- 8. Блюда
CREATE TABLE product (
    product_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    product_name varchar(150) NOT NULL CHECK (trim(product_name) <> ''),
    product_category_id uuid NOT NULL REFERENCES product_category(product_category_id),
    price numeric(10, 2) NOT NULL CHECK (price >= 0),
    restaurant_id uuid NOT NULL REFERENCES restaurant(restaurant_id),
    photo_url text CHECK (photo_url IS NULL OR trim(photo_url) <> ''),
    rating numeric(3, 2) CHECK (rating IS NULL OR (rating >= 0 AND rating <= 5)),
    status product_status NOT NULL DEFAULT 'доступно',
    description text NOT NULL CHECK (trim(description) <> '')
);

-- 9. Заказы
CREATE TABLE "order" (
    order_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    courier_id uuid NOT NULL REFERENCES courier(courier_id),
    client_id uuid NOT NULL REFERENCES client(client_id),
    address_id uuid NOT NULL REFERENCES address(address_id),
    restaurant_id uuid NOT NULL REFERENCES restaurant(restaurant_id),
    order_timestamp timestamp NOT NULL DEFAULT localtimestamp,
    delivery_timestamp timestamp,
    order_amount numeric(12, 2) NOT NULL CHECK (order_amount > 0),
    commission numeric(12, 2) NOT NULL,
    total_amount numeric(12, 2) NOT NULL,
    status order_status NOT NULL DEFAULT 'создан',
    pay_status order_pay_status NOT NULL DEFAULT 'ожидает',
    description text,
    CONSTRAINT fk_order_client_address FOREIGN KEY (client_id, address_id)
        REFERENCES client_address(client_id, address_id),
    CONSTRAINT chk_order_delivery_time CHECK (
        delivery_timestamp IS NULL OR delivery_timestamp >= order_timestamp
    ),
    CONSTRAINT chk_order_delivered_has_time CHECK (
        status <> 'доставлен' OR delivery_timestamp IS NOT NULL
    ),
    CONSTRAINT chk_order_commission CHECK (
        commission = round(order_amount * 0.10, 2)
    ),
    CONSTRAINT chk_order_total CHECK (
        total_amount = round(order_amount + commission, 2) AND total_amount >= 1000
    )
);

-- 10. Попытки оплаты
CREATE TABLE payment (
    payment_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    order_id uuid NOT NULL REFERENCES "order"(order_id),
    payment_type payment_type NOT NULL,
    amount numeric(12, 2) NOT NULL CHECK (amount >= 1000),
    transaction_code varchar(100) NOT NULL UNIQUE CHECK (trim(transaction_code) <> ''),
    payment_timestamp timestamp NOT NULL DEFAULT localtimestamp,
    status payment_status NOT NULL
);

CREATE UNIQUE INDEX uq_payment_one_success_per_order
    ON payment (order_id)
    WHERE status = 'успех';

-- 11. Состав заказа
CREATE TABLE order_structure (
    order_id uuid NOT NULL REFERENCES "order"(order_id),
    product_id uuid NOT NULL REFERENCES product(product_id),
    quantity numeric(10, 3) NOT NULL CHECK (quantity > 0),
    PRIMARY KEY (order_id, product_id)
);

-- 12. Отзывы
CREATE TABLE review (
    review_id uuid PRIMARY KEY DEFAULT exts.uuid_generate_v4(),
    client_id uuid NOT NULL REFERENCES client(client_id),
    review_timestamp timestamp NOT NULL DEFAULT localtimestamp,
    entity_id uuid NOT NULL,
    entity_type review_entity_type NOT NULL,
    order_id uuid NOT NULL REFERENCES "order"(order_id),
    description text NOT NULL CHECK (trim(description) <> ''),
    photo_url text CHECK (photo_url IS NULL OR trim(photo_url) <> ''),
    rating numeric(3, 2) NOT NULL CHECK (rating >= 1 AND rating <= 5),
    CONSTRAINT uq_review_order_entity UNIQUE (order_id, entity_type, entity_id)
);
