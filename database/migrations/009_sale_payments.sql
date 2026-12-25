-- Payment methods on sales invoices. A bill can be split across several modes (e.g. cash + UPI);
-- the payments add up to total_amount - exchange_credit. Exchange credit is not a payment.
-- Additive only: existing invoices are untouched and simply have no payment rows ("Payment not recorded").
-- Safe to run more than once.
USE textile_inventory;

CREATE TABLE IF NOT EXISTS sale_payments (
  id INT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
  sale_id INT UNSIGNED NOT NULL,
  mode ENUM('cash','upi','card','bank') NOT NULL,
  amount DECIMAL(14,2) NOT NULL,
  reference VARCHAR(60) NULL,  -- UPI transaction id, card last digits, bank ref
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE,
  INDEX idx_payment_sale (sale_id)
) ENGINE=InnoDB;
