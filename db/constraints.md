# Обоснование ограничений (FOOD-101)

Схема: `bulatov_food`

---

## Enum-типы

Все перечисления реализованы через `CREATE TYPE ... AS ENUM` по требованию BR-11.5 (исключение опечаток со стороны приложения и строгий контракт значений).

| Тип | Значения | BR |
|---|---|---|
| `restaurant_status` | `'активен'`, `'неактивен'` | BR-4.3 |
| `product_status` | `'доступно'`, `'нет_в_наличии'`, `'архив'` | BR-5.5 |
| `courier_status` | `'свободен'`, `'занят'`, `'на_доставке'`, `'уволен'` | BR-6.2 |
| `order_status` | `'создан'`, `'готовится'`, `'в_доставке'`, `'доставлен'`, `'отменён'` | BR-7.7 |
| `order_pay_status` | `'ожидает'`, `'оплачен'`, `'ошибка'` | BR-7.9 |
| `payment_status` | `'успех'`, `'ошибка'`, `'в_обработке'` | BR-8.2 |
| `payment_type` | `'карта'`, `'наличные'`, `'безнал'` | BR-8.2 |
| `review_entity_type` | `'блюдо'`, `'ресторан'`, `'заказ'` | BR-9.1 |

---

## Ловушки

### Ловушка 1: `payment` — неполная сущность

**Какие атрибуты добавил в `payment` и почему (BR-8.2, BR-8.3, BR-8.5):**

- `payment_type` (`payment_type`, NOT NULL) — способ оплаты конкретной попытки (`'карта'`, `'наличные'`, `'безнал'`).
- `amount` (`numeric(12,2)`, NOT NULL) — сумма транзакции, сверяется с `order.total_amount` триггером `trg_payment_amount` (BR-8.4).
- `transaction_code` (`varchar(100)`, NOT NULL, UNIQUE) — внешний идентификатор транзакции от платёжного провайдера (BR-8.3). Данные банковских карт не хранятся (BR-1.7, BR-8.5).
- `payment_timestamp` (`timestamp`, NOT NULL) — дата и время попытки оплаты (BR-8.2, BR-11.2).
- `status` (`payment_status`, NOT NULL) — результат попытки (`'успех'`, `'ошибка'`, `'в_обработке'`).

**Где хранится тип оплаты — `payment` или `order` (BR-8.6):**

В таблице `payment`. По BR-8.6 у одного заказа может быть несколько попыток оплаты разными способами (например, неудачная оплата картой и последующая оплата наличными). Хранение способа оплаты в `"order"` сделало бы невозможным корректный учёт нескольких попыток.

### Ловушка 2: `order.address_id` — принадлежность клиенту (BR-7.4)

**Как обеспечено, что адрес доставки принадлежит клиенту:**

Реализован составной внешний ключ `fk_order_client_address`:
`FOREIGN KEY (client_id, address_id) REFERENCES client_address(client_id, address_id)`.
Он на уровне ядра СУБД гарантирует, что в заказ можно подставить только такую пару `(client_id, address_id)`, которая существует в таблице связей `client_address`. Оформить доставку на чужой адрес невозможно.

### Ловушка 3: `order_structure` — один ресторан в заказе (BR-7.3)

**Как обеспечено, что все блюда из `order.restaurant_id`:**

Реализован BEFORE INSERT OR UPDATE триггер `trg_order_structure_restaurant` (функция `check_order_structure_restaurant()`). Перед записью позиции заказа триггер сравнивает `product.restaurant_id` с `order.restaurant_id` и при несовпадении прерывает операцию с исключением. Такой способ сохраняет чистый PK `(order_id, product_id)` без избыточного дублирования `restaurant_id` в `order_structure`.

### Ловушка 4: `review` — полиморфизм (BR-9.1)

**Как реализована валидность `review.entity_id`:**

Сохранён полиморфный дизайн из концептуальной схемы (`entity_type` + `entity_id`), так как один внешний ключ не может ссылаться сразу на три таблицы (`product`, `restaurant`, `"order"`). Чтобы исключить «битые» ссылки без усложнения модели тремя отдельными таблицами отзывов, добавлен BEFORE INSERT OR UPDATE триггер `trg_review_entity` (функция `check_review_entity()`), который в зависимости от `entity_type` проверяет существование `entity_id` в соответствующей таблице.

---

## CHECK-ограничения

| Таблица | Столбец | Условие | BR | Обоснование |
|---|---|---|---|---|
| `client` | `login` | `trim(login) <> ''` | BR-2.1, BR-11.3 | Запрет пустых и пробельных логинов |
| `client` | `password` | `length(password) = 32` | BR-2.3 | Пароль хранится в виде MD5-хэша фиксированной длины 32 символа |
| `client` | `phone_number` | `trim(phone_number) <> ''` | BR-2.1, BR-11.3 | Телефон обязателен и не может быть пустой строкой |
| `address` | `street`, `house_number` | `trim(...) <> ''` | BR-3.1, BR-11.3 | Улица и номер дома обязательны и не пусты |
| `address` | `apartment_office` | `apartment_office IS NULL OR trim(apartment_office) <> ''` | BR-3.2, BR-11.3 | Поле опционально, но если заполнено — не пустая строка |
| `restaurant` | `restaurant_name`, `description`, `company_details` | `trim(...) <> ''` | BR-4.1, BR-4.5, BR-11.3 | Обязательные текстовые поля ресторана не могут быть пустыми |
| `restaurant` | `rating` | `rating IS NULL OR (rating >= 0 AND rating <= 5)` | BR-4.2, BR-9.7 | Рейтинг ресторана в диапазоне от 0 до 5 либо NULL при отсутствии отзывов |
| `restaurant` | `work_start`, `work_end` | `work_end > work_start` | BR-4.4 | Время закрытия ресторана должно быть позже времени открытия |
| `courier` | `fio`, `phone_number` | `trim(...) <> ''` | BR-6.1, BR-11.3 | ФИО и телефон курьера не могут быть пустыми |
| `courier` | `coefficient` | `coefficient BETWEEN 0.1 AND 0.5` | BR-6.4 | Коэффициент курьера допустим строго в пределах от 0.1 до 0.5 включительно |
| `courier` | `hire_date`, `dismissal_date` | `dismissal_date IS NULL OR dismissal_date >= hire_date` | BR-6.1, BR-6.3 | Дата увольнения не может быть раньше даты найма |
| `courier` | `status`, `dismissal_date` | `status <> 'уволен' OR dismissal_date IS NOT NULL` | BR-6.3 | Уволенный курьер обязан иметь заполненную дату увольнения |
| `courier_pay` | `year` | `year BETWEEN 2000 AND 2100` | BR-10.2, BR-11.6 | Разумный диапазон календарного года для расчётного периода |
| `courier_pay` | `month` | `month BETWEEN 1 AND 12` | BR-10.2 | Номер месяца от 1 до 12 |
| `courier_pay` | `amount` | `amount >= 0` | BR-10.4 | Сумма зарплаты курьера неотрицательна |
| `courier_pay` | `coefficient_used` | `coefficient_used BETWEEN 0.1 AND 0.5` | BR-6.4, BR-10.2 | Применённый при расчёте коэффициент в диапазоне от 0.1 до 0.5 |
| `product_category` | `product_category_name` | `trim(product_category_name) <> ''` | BR-5.7, BR-11.3 | Название категории не может быть пустым |
| `product` | `product_name`, `description` | `trim(...) <> ''` | BR-5.2, BR-11.3 | Название и описание блюда не могут быть пустыми |
| `product` | `price` | `price >= 0` | BR-5.3 | Цена блюда неотрицательна |
| `product` | `rating` | `rating IS NULL OR (rating >= 0 AND rating <= 5)` | BR-5.4, BR-9.7 | Рейтинг блюда от 0 до 5 либо NULL при отсутствии отзывов |
| `product` | `photo_url` | `photo_url IS NULL OR trim(photo_url) <> ''` | BR-5.6, BR-11.3 | Ссылка на фото опциональна, но не может быть пустой строкой |
| `"order"` | `order_amount` | `order_amount > 0` | BR-7.10 | Стоимость блюд в заказе положительна |
| `"order"` | `commission` | `commission = round(order_amount * 0.10, 2)` | BR-1.4, BR-7.10 | Комиссия сервиса строго 10% от стоимости блюд |
| `"order"` | `total_amount` | `total_amount = round(order_amount + commission, 2) AND total_amount >= 1000` | BR-1.8, BR-7.10, BR-7.11 | Итоговая сумма равна стоимости блюд плюс комиссия и не меньше 1000 ₽ |
| `"order"` | `order_timestamp`, `delivery_timestamp` | `delivery_timestamp IS NULL OR delivery_timestamp >= order_timestamp` | BR-7.13 | Время окончания доставки не может быть раньше создания заказа |
| `"order"` | `status`, `delivery_timestamp` | `status <> 'доставлен' OR delivery_timestamp IS NOT NULL` | BR-7.12 | Доставленный заказ обязан иметь зафиксированное время окончания доставки |
| `payment` | `amount` | `amount >= 1000` | BR-1.8, BR-8.4 | Сумма оплаты не ниже минимального заказа (точное равенство с `order.total_amount` проверяет триггер `trg_payment_amount`) |
| `payment` | `transaction_code` | `trim(transaction_code) <> ''` | BR-8.2, BR-8.3 | Внешний код транзакции не может быть пустым |
| `order_structure` | `quantity` | `quantity > 0` | BR-7.15 | Количество блюда строго положительное, тип `numeric(10,3)` допускает дробные значения |
| `review` | `description` | `trim(description) <> ''` | BR-9.3, BR-11.3 | Текст отзыва обязателен и не может быть пустым |
| `review` | `photo_url` | `photo_url IS NULL OR trim(photo_url) <> ''` | BR-9.3, BR-11.3 | Фото в отзыве опционально, но не пустая строка |
| `review` | `rating` | `rating >= 1 AND rating <= 5` | BR-9.4 | Оценка в отзыве строго от 1 до 5 |

---

## UNIQUE-ограничения

| Таблица | Столбцы | BR | Обоснование |
|---|---|---|---|
| `client` | `login` | BR-2.2 | Логин клиента уникален в системе |
| `client` | `phone_number` | BR-2.2 | Телефон клиента уникален в системе |
| `client_address` | `(client_id, address_id)` (PK) | BR-2.5 | Один и тот же адрес нельзя привязать к одному клиенту дважды |
| `restaurant` | `address_id` | BR-3.3 | Два разных ресторана не могут делить один физический адрес |
| `courier` | `phone_number` | BR-6.1, BR-11.4 | Телефон курьера уникален для идентификации сотрудника |
| `courier_pay` | `(year, month, courier_id)` (PK) | BR-10.3 | У одного курьера ровно одна запись выплаты за месяц |
| `product_category` | `product_category_name` | BR-5.7 | Справочник категорий не должен содержать дубликатов названий |
| `payment` | `transaction_code` | BR-8.3 | Внешний идентификатор финансовой транзакции уникален |
| `payment` | `(order_id) WHERE status = 'успех'` (частичный индекс `uq_payment_one_success_per_order`) | BR-8.1 | У одного заказа может быть не более одной успешной попытки оплаты |
| `order_structure` | `(order_id, product_id)` (PK) | BR-7.16 | Одно и то же блюдо не может повторяться в заказе дважды |
| `review` | `(order_id, entity_type, entity_id)` | BR-9.5 | В рамках одного заказа клиент оставляет не более одного отзыва на конкретный объект |

---

## FK-ограничения

По BR-3.5 каскадное удаление адресов не используется (поведение `NO ACTION` / `RESTRICT` по умолчанию), чтобы сохранять историю заказов и адресов.

| Таблица | Столбцы | → Таблица | BR | Обоснование |
|---|---|---|---|---|
| `client_address` | `client_id` | `client(client_id)` | BR-2.4 | Привязка адреса к существующему клиенту |
| `client_address` | `address_id` | `address(address_id)` | BR-2.4, BR-3.5 | Ссылка на существующий адрес |
| `restaurant` | `address_id` | `address(address_id)` | BR-3.3 | Ресторан имеет ровно один существующий адрес |
| `courier_pay` | `courier_id` | `courier(courier_id)` | BR-10.2 | Выплата относится к существующему курьеру |
| `product` | `product_category_id` | `product_category(product_category_id)` | BR-5.1 | Блюдо принадлежит ровно одной категории |
| `product` | `restaurant_id` | `restaurant(restaurant_id)` | BR-5.1 | Блюдо принадлежит ровно одному ресторану |
| `"order"` | `courier_id` | `courier(courier_id)` | BR-7.5 | Доставку заказа выполняет существующий курьер |
| `"order"` | `client_id` | `client(client_id)` | BR-7.2 | Заказ привязан к существующему клиенту |
| `"order"` | `address_id` | `address(address_id)` | BR-7.4 | Заказ доставляется по существующему адресу |
| `"order"` | `restaurant_id` | `restaurant(restaurant_id)` | BR-7.2 | Заказ привязан к одному ресторану |
| `"order"` | `(client_id, address_id)` | `client_address(client_id, address_id)` | BR-7.4 | Гарантия, что адрес доставки принадлежит именно клиенту заказа |
| `payment` | `order_id` | `"order"(order_id)` | BR-8.1 | Попытка оплаты привязана к существующему заказу |
| `order_structure` | `order_id` | `"order"(order_id)` | BR-7.14 | Позиция принадлежит существующему заказу |
| `order_structure` | `product_id` | `product(product_id)` | BR-7.14 | Позиция ссылается на существующее блюдо |
| `review` | `client_id` | `client(client_id)` | BR-9.1 | Отзыв оставлен существующим клиентом |
| `review` | `order_id` | `"order"(order_id)` | BR-9.2 | Отзыв всегда связан с конкретным заказом |

---

## NOT NULL (только бизнес-обязательные)

| Таблица | Столбец | BR | Обоснование |
|---|---|---|---|
| `client` | `login`, `password`, `phone_number` | BR-2.1, BR-11.3 | Регистрация клиента невозможна без логина, пароля и телефона |
| `restaurant` | `work_start`, `work_end`, `company_details` | BR-4.4, BR-4.5, BR-11.3 | График работы и юридические реквизиты обязательны для партнёра |
| `courier` | `hire_date`, `coefficient` | BR-6.1, BR-6.4 | У любого курьера есть дата найма и действующий коэффициент расчёта |
| `"order"` | `order_amount`, `commission`, `total_amount` | BR-7.10, BR-11.3 | Все три финансовых компонента заказа обязательны для учёта и отчётности |
| `payment` | `transaction_code`, `payment_type`, `amount`, `status` | BR-8.2, BR-8.3 | Каждая попытка оплаты обязана фиксировать способ, сумму, внешний ID и итог |

---

## NULL (осознанно разрешено)

| Таблица | Столбец | BR | Почему NULL |
|---|---|---|---|
| `address` | `apartment_office` | BR-3.2, BR-11.3 | Частные дома и отдельные входы не имеют номера квартиры или офиса |
| `restaurant` | `rating` | BR-9.7 | При отсутствии отзывов агрегированный рейтинг равен NULL |
| `product` | `photo_url` | BR-5.6, BR-11.3 | Фотография блюда необязательна |
| `product` | `rating` | BR-9.7 | При отсутствии отзывов агрегированный рейтинг равен NULL |
| `courier` | `dismissal_date` | BR-6.3, BR-11.3 | У работающего курьера даты увольнения нет |
| `"order"` | `delivery_timestamp` | BR-7.12, BR-11.3 | Заполняется только когда заказ переходит в статус `'доставлен'` |
| `"order"` | `description` | BR-11.3 | Комментарий клиента к заказу необязателен |
| `review` | `photo_url` | BR-9.3, BR-11.3 | Фотография к отзыву необязательна |

---

## DEFAULT и GENERATED

| Таблица | Столбец | Что | Обоснование |
|---|---|---|---|
| Все сущности с UUID PK | `*_id` | `DEFAULT exts.uuid_generate_v4()` | BR-11.1 — серверная генерация UUID через расширение в схеме `exts` |
| `courier` | `coefficient` | `DEFAULT 0.1` | BR-6.5 — стартовый коэффициент нового курьера равен 0.1 |
| `courier` | `status` | `DEFAULT 'свободен'` | BR-6.2 — новый активный курьер доступен для заказов |
| `restaurant` | `status` | `DEFAULT 'активен'` | BR-4.3 — добавляемый ресторан по умолчанию активен |
| `product` | `status` | `DEFAULT 'доступно'` | BR-5.5 — новое блюдо по умолчанию доступно к заказу |
| `"order"` | `status`, `pay_status`, `order_timestamp` | `'создан'`, `'ожидает'`, `localtimestamp` | BR-7.7, BR-7.9, BR-11.2 — начальные состояния заказа и время сервера без таймзоны |
| `"order"` | `commission`, `total_amount` | Обычные столбцы `numeric(12,2)` с `CHECK` | Явное хранение с проверкой формулы (`10%` и `order_amount + commission >= 1000`) сохраняет совместимость с прямым INSERT и фиксирует финансовые суммы в таблице на момент заказа |

---

## Технические решения и нормализация (3НФ)

- **Имя таблицы `"order"` (BR-13.1):** сохранено исходное имя из ERD в двойных кавычках (`"order"`), чтобы полностью соответствовать контракту тестовых запросов.
- **Повторные вызовы `insert_test_data(value)` (FOOD-102):** процедура работает в аддитивном режиме — каждый вызов генерирует новый уникальный набор сущностей и связей и добавляет их в таблицы без конфликтов по `UNIQUE` и `PK`. Для полной очистки используется отдельная процедура `erase_test_data()`.
- **Нормализация (3НФ):**
  - Все таблицы находятся в 1НФ (атомарные атрибуты, отсутствие повторяющихся групп, строгие типы).
  - Все таблицы в 2НФ: у таблиц с составными ключами (`client_address`, `order_structure`, `courier_pay`) каждый неключевой атрибут (`quantity`, `amount`, `coefficient_used`) зависит от полного первичного ключа.
  - Все таблицы в 3НФ: нет транзитивных зависимостей неключевых атрибутов от других неключевых атрибутов; справочники категорий и адресов вынесены в отдельные таблицы.
  - **Осознанные исключения:**
    - `order.commission` и `order.total_amount` — вычисляемые финансовые поля, хранятся явно и защищены `CHECK`-ограничениями (BR-1.4, BR-7.10), чтобы зафиксировать исторические суммы заказа даже при возможном изменении тарифов в будущем.
    - `product.rating` и `restaurant.rating` — денормализованные агрегаты среднего рейтинга, автоматически пересчитываемые триггером `rating_change` (BR-9.6, BR-9.7) для быстрого чтения витрины без тяжёлых агрегаций на каждый запрос.
    - `review.entity_id + entity_type` — полиморфная ссылка, не нарушает 3НФ и контролируется триггером `trg_review_entity`.
