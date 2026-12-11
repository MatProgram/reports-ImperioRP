-- ============================================================================
-- Base de datos para reports-system (oxmysql / InnoDB / utf8mb4)
-- ============================================================================

CREATE TABLE IF NOT EXISTS `reports` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `titulo` VARCHAR(100) NOT NULL,
    `tipo` ENUM('ayuda', 'incumplimiento') NOT NULL DEFAULT 'ayuda',
    `autor_identifier` VARCHAR(64) NOT NULL,
    `autor_name` VARCHAR(100) NOT NULL,
    `reportado_identifier` VARCHAR(64) NULL DEFAULT NULL,
    `reportado_name` VARCHAR(100) NULL DEFAULT NULL,
    `estado` ENUM('abierto', 'atendiendo', 'resuelto', 'cerrado') NOT NULL DEFAULT 'abierto',
    `etiqueta` VARCHAR(64) NULL DEFAULT NULL,
    `admin_asignado_identifier` VARCHAR(64) NULL DEFAULT NULL,
    `admin_asignado_name` VARCHAR(100) NULL DEFAULT NULL,
    `fecha_creacion` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `fecha_cierre` DATETIME NULL DEFAULT NULL,
    `coords_autor_x` DOUBLE NOT NULL DEFAULT 0,
    `coords_autor_y` DOUBLE NOT NULL DEFAULT 0,
    `coords_autor_z` DOUBLE NOT NULL DEFAULT 0,
    PRIMARY KEY (`id`),
    INDEX `idx_reports_autor` (`autor_identifier`),
    INDEX `idx_reports_autor_estado` (`autor_identifier`, `estado`),
    INDEX `idx_reports_estado` (`estado`),
    INDEX `idx_reports_estado_fecha` (`estado`, `fecha_creacion`),
    INDEX `idx_reports_estado_etiqueta` (`estado`, `etiqueta`),
    INDEX `idx_reports_admin` (`admin_asignado_identifier`),
    INDEX `idx_reports_fecha_creacion` (`fecha_creacion`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `reports_messages` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `report_id` INT UNSIGNED NOT NULL,
    `autor_identifier` VARCHAR(64) NOT NULL,
    `autor_name` VARCHAR(100) NOT NULL,
    `es_staff` TINYINT(1) NOT NULL DEFAULT 0,
    `mensaje` TEXT NOT NULL,
    `imagen_url` TEXT NULL DEFAULT NULL,
    `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    INDEX `idx_messages_report_fecha` (`report_id`, `fecha`),
    CONSTRAINT `fk_messages_report`
        FOREIGN KEY (`report_id`) REFERENCES `reports` (`id`)
        ON DELETE CASCADE
        ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `reports_logs` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `report_id` INT UNSIGNED NOT NULL,
    `tipo_evento` ENUM('crear', 'mensaje', 'asignar', 'etiqueta', 'resolver', 'cerrar') NOT NULL,
    `descripcion` TEXT NOT NULL,
    `autor_name` VARCHAR(100) NOT NULL,
    `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    INDEX `idx_logs_report_fecha` (`report_id`, `fecha`),
    CONSTRAINT `fk_logs_report`
        FOREIGN KEY (`report_id`) REFERENCES `reports` (`id`)
        ON DELETE CASCADE
        ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `staff_stats` (
    `identifier` VARCHAR(64) NOT NULL,
    `name` VARCHAR(100) NOT NULL,
    `reportes_resueltos` INT UNSIGNED NOT NULL DEFAULT 0,
    `reportes_cerrados` INT UNSIGNED NOT NULL DEFAULT 0,
    `reportes_inacabados` INT UNSIGNED NOT NULL DEFAULT 0,
    `tiempo_total_resolucion_segundos` BIGINT UNSIGNED NOT NULL DEFAULT 0,
    `tiempo_mas_corto_segundos` INT UNSIGNED NULL DEFAULT NULL,
    `tiempo_mas_largo_segundos` INT UNSIGNED NULL DEFAULT NULL,
    PRIMARY KEY (`identifier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `reports_invited` (
    `report_id` INT UNSIGNED NOT NULL,
    `identifier` VARCHAR(64) NOT NULL,
    `name` VARCHAR(100) NOT NULL,
    PRIMARY KEY (`report_id`, `identifier`),
    CONSTRAINT `fk_invited_report`
        FOREIGN KEY (`report_id`) REFERENCES `reports` (`id`)
        ON DELETE CASCADE
        ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `staff_chat_messages` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `autor_identifier` VARCHAR(64) NOT NULL,
    `autor_name` VARCHAR(100) NOT NULL,
    `rank_label` VARCHAR(32) NOT NULL DEFAULT 'STAFF',
    `rank_color` VARCHAR(16) NOT NULL DEFAULT '#60a5fa',
    `mensaje` TEXT NOT NULL,
    `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    INDEX `idx_staff_chat_fecha` (`fecha`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `reports_tags` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `nombre` VARCHAR(64) NOT NULL,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_reports_tags_nombre` (`nombre`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `staff_stars` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `identifier` VARCHAR(64) NOT NULL,
    `staff_name` VARCHAR(100) NOT NULL,
    `week_label` VARCHAR(64) NOT NULL,
    `total_closed` INT UNSIGNED NOT NULL DEFAULT 0,
    `awarded_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    INDEX `idx_staff_stars_id` (`identifier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `staff_actions_log` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `staff_identifier` VARCHAR(64) NOT NULL,
    `staff_name` VARCHAR(100) NOT NULL,
    `action` VARCHAR(40) NOT NULL,
    `target_identifier` VARCHAR(64) NULL DEFAULT NULL,
    `target_name` VARCHAR(100) NULL DEFAULT NULL,
    `report_id` INT UNSIGNED NULL DEFAULT NULL,
    `details` TEXT NULL DEFAULT NULL,
    `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    INDEX `idx_staff_actions_fecha` (`fecha`),
    INDEX `idx_staff_actions_staff` (`staff_identifier`, `fecha`),
    INDEX `idx_staff_actions_report` (`report_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
