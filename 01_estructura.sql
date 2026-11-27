/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI: Logística Inteligente de Medicamentos
   Etapa 2 - Script 01: creación de la base de datos, tablas,
   claves, restricciones e índices.
   Grupo 08 - Motor: Microsoft SQL Server 2017 o superior.

   ORDEN DE EJECUCIÓN (cada script en SSMS, con F5):
     01_estructura.sql        base de datos, 17 tablas, claves, restricciones e índices
     02_funciones_vistas.sql  funciones y vistas
     03_procedimientos.sql    procedimientos almacenados del circuito
     04_triggers.sql          triggers de reglas e integridad
     05_datos.sql             datos simulados (los triggers validan la carga,
                              por eso se ejecuta después del 04)
     06_seguridad.sql         roles, usuarios y permisos
     07_consultas_kpis.sql    indicadores, trazabilidad y consultas de negocio
     08_pruebas.sql           pruebas automáticas: el resumen final debe
                              mostrar 0 diferencias

   Este script borra y recrea la base AndreaniLogistica si ya existe, por lo
   que toda la secuencia puede volver a ejecutarse desde cero.
   ===================================================================== */

USE master;
GO
-- Opciones requeridas por el índice filtrado de CargaDespacho (SSMS las usa
-- por defecto; sqlcmd no, por eso se fijan explícitamente)
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

IF DB_ID('AndreaniLogistica') IS NOT NULL
BEGIN
    ALTER DATABASE AndreaniLogistica SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE AndreaniLogistica;
END
GO

CREATE DATABASE AndreaniLogistica;
GO

USE AndreaniLogistica;
GO

/* ---------------------------------------------------------------------
   PEDIDOS Y CLIENTES
   --------------------------------------------------------------------- */

CREATE TABLE dbo.EmpresaCliente (
    id_empresa      INT IDENTITY(1,1) NOT NULL,
    razon_social    VARCHAR(120)      NOT NULL,
    cuit            CHAR(11)          NOT NULL,
    tipo            VARCHAR(15)       NOT NULL,
    CONSTRAINT PK_EmpresaCliente PRIMARY KEY (id_empresa),
    CONSTRAINT UQ_EmpresaCliente_cuit UNIQUE (cuit),
    CONSTRAINT CK_EmpresaCliente_tipo CHECK (tipo IN ('LABORATORIO','DROGUERIA','DISTRIBUIDOR')),
    CONSTRAINT CK_EmpresaCliente_cuit CHECK (cuit NOT LIKE '%[^0-9]%')
);
GO

CREATE TABLE dbo.Destino (
    id_destino      INT IDENTITY(1,1) NOT NULL,
    nombre          VARCHAR(120)      NOT NULL,
    tipo            VARCHAR(10)       NOT NULL,
    direccion       VARCHAR(150)      NOT NULL,
    localidad       VARCHAR(80)       NOT NULL,
    zona            VARCHAR(30)       NOT NULL,
    CONSTRAINT PK_Destino PRIMARY KEY (id_destino),
    CONSTRAINT CK_Destino_tipo CHECK (tipo IN ('FARMACIA','CLINICA','HOSPITAL'))
);
GO

/* ---------------------------------------------------------------------
   ALMACÉN
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Producto (
    id_producto     INT IDENTITY(1,1) NOT NULL,
    codigo          VARCHAR(20)       NOT NULL,
    nombre          VARCHAR(120)      NOT NULL,
    id_empresa      INT               NOT NULL,
    temp_min        DECIMAL(4,1)      NOT NULL,
    temp_max        DECIMAL(4,1)      NOT NULL,
    cadena_frio     BIT               NOT NULL,
    CONSTRAINT PK_Producto PRIMARY KEY (id_producto),
    CONSTRAINT UQ_Producto_codigo UNIQUE (codigo),
    CONSTRAINT FK_Producto_EmpresaCliente FOREIGN KEY (id_empresa) REFERENCES dbo.EmpresaCliente (id_empresa),
    CONSTRAINT CK_Producto_rango_temp CHECK (temp_min < temp_max)
);
GO

CREATE TABLE dbo.ZonaAlmacenamiento (
    id_zona         INT IDENTITY(1,1) NOT NULL,
    nombre          VARCHAR(50)       NOT NULL,
    tipo            VARCHAR(12)       NOT NULL,
    temp_min        DECIMAL(4,1)      NOT NULL,
    temp_max        DECIMAL(4,1)      NOT NULL,
    CONSTRAINT PK_ZonaAlmacenamiento PRIMARY KEY (id_zona),
    CONSTRAINT UQ_ZonaAlmacenamiento_nombre UNIQUE (nombre),
    CONSTRAINT CK_ZonaAlmacenamiento_tipo CHECK (tipo IN ('AMBIENTE','CONTROLADA','REFRIGERADA')),
    CONSTRAINT CK_ZonaAlmacenamiento_rango_temp CHECK (temp_min < temp_max)
);
GO

CREATE TABLE dbo.Lote (
    id_lote             INT IDENTITY(1,1) NOT NULL,
    id_producto         INT               NOT NULL,
    nro_lote            VARCHAR(30)       NOT NULL,
    fecha_vencimiento   DATE              NOT NULL,
    fecha_ingreso       DATETIME2(0)      NOT NULL CONSTRAINT DF_Lote_fecha_ingreso DEFAULT (SYSDATETIME()),
    id_zona             INT               NOT NULL,
    cantidad_ingreso    INT               NOT NULL,
    stock_actual        INT               NOT NULL,
    estado              VARCHAR(10)       NOT NULL CONSTRAINT DF_Lote_estado DEFAULT ('HABILITADO'),
    CONSTRAINT PK_Lote PRIMARY KEY (id_lote),
    CONSTRAINT UQ_Lote_producto_nro UNIQUE (id_producto, nro_lote),
    CONSTRAINT FK_Lote_Producto FOREIGN KEY (id_producto) REFERENCES dbo.Producto (id_producto),
    CONSTRAINT FK_Lote_ZonaAlmacenamiento FOREIGN KEY (id_zona) REFERENCES dbo.ZonaAlmacenamiento (id_zona),
    CONSTRAINT CK_Lote_cantidad_ingreso CHECK (cantidad_ingreso > 0),
    CONSTRAINT CK_Lote_stock CHECK (stock_actual BETWEEN 0 AND cantidad_ingreso),
    CONSTRAINT CK_Lote_estado CHECK (estado IN ('HABILITADO','BLOQUEADO')),
    CONSTRAINT CK_Lote_vencimiento CHECK (fecha_vencimiento > CAST(fecha_ingreso AS DATE))
);
GO

CREATE TABLE dbo.Pedido (
    id_pedido           INT IDENTITY(1,1) NOT NULL,
    id_empresa          INT               NOT NULL,
    nro_orden           VARCHAR(30)       NOT NULL,
    id_destino          INT               NOT NULL,
    fecha_recepcion     DATETIME2(0)      NOT NULL CONSTRAINT DF_Pedido_fecha_recepcion DEFAULT (SYSDATETIME()),
    fecha_solicitada    DATE              NOT NULL,
    fecha_comprometida  DATE              NULL,
    estado              VARCHAR(12)       NOT NULL CONSTRAINT DF_Pedido_estado DEFAULT ('RECIBIDO'),
    CONSTRAINT PK_Pedido PRIMARY KEY (id_pedido),
    CONSTRAINT UQ_Pedido_empresa_orden UNIQUE (id_empresa, nro_orden),
    CONSTRAINT FK_Pedido_EmpresaCliente FOREIGN KEY (id_empresa) REFERENCES dbo.EmpresaCliente (id_empresa),
    CONSTRAINT FK_Pedido_Destino FOREIGN KEY (id_destino) REFERENCES dbo.Destino (id_destino),
    CONSTRAINT CK_Pedido_estado CHECK (estado IN ('RECIBIDO','VALIDADO','EN_PICKING','DESPACHADO','ENTREGADO','RECHAZADO')),
    CONSTRAINT CK_Pedido_fecha_solicitada CHECK (fecha_solicitada >= CAST(fecha_recepcion AS DATE)),
    CONSTRAINT CK_Pedido_fecha_comprometida CHECK (fecha_comprometida IS NULL OR fecha_comprometida >= CAST(fecha_recepcion AS DATE))
);
GO

CREATE TABLE dbo.DetallePedido (
    id_pedido       INT NOT NULL,
    id_producto     INT NOT NULL,
    cantidad        INT NOT NULL,
    CONSTRAINT PK_DetallePedido PRIMARY KEY (id_pedido, id_producto),
    CONSTRAINT FK_DetallePedido_Pedido FOREIGN KEY (id_pedido) REFERENCES dbo.Pedido (id_pedido),
    CONSTRAINT FK_DetallePedido_Producto FOREIGN KEY (id_producto) REFERENCES dbo.Producto (id_producto),
    CONSTRAINT CK_DetallePedido_cantidad CHECK (cantidad > 0)
);
GO

/* ---------------------------------------------------------------------
   PREPARACIÓN (PICKING) Y EMPAQUE
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Operario (
    id_operario     INT IDENTITY(1,1) NOT NULL,
    legajo          VARCHAR(10)       NOT NULL,
    nombre          VARCHAR(60)       NOT NULL,
    apellido        VARCHAR(60)       NOT NULL,
    CONSTRAINT PK_Operario PRIMARY KEY (id_operario),
    CONSTRAINT UQ_Operario_legajo UNIQUE (legajo)
);
GO

CREATE TABLE dbo.Picking (
    id_picking              INT IDENTITY(1,1) NOT NULL,
    id_pedido               INT               NOT NULL,
    id_producto             INT               NOT NULL,
    id_lote                 INT               NOT NULL,
    id_operario             INT               NOT NULL,
    cantidad                INT               NOT NULL,
    estado                  VARCHAR(10)       NOT NULL CONSTRAINT DF_Picking_estado DEFAULT ('ASIGNADO'),
    motivo_bloqueo          VARCHAR(10)       NULL,
    fecha_hora_asignacion   DATETIME2(0)      NOT NULL CONSTRAINT DF_Picking_fecha_asignacion DEFAULT (SYSDATETIME()),
    fecha_hora_resolucion   DATETIME2(0)      NULL,
    CONSTRAINT PK_Picking PRIMARY KEY (id_picking),
    CONSTRAINT FK_Picking_DetallePedido FOREIGN KEY (id_pedido, id_producto) REFERENCES dbo.DetallePedido (id_pedido, id_producto),
    CONSTRAINT FK_Picking_Lote FOREIGN KEY (id_lote) REFERENCES dbo.Lote (id_lote),
    CONSTRAINT FK_Picking_Operario FOREIGN KEY (id_operario) REFERENCES dbo.Operario (id_operario),
    CONSTRAINT CK_Picking_cantidad CHECK (cantidad > 0),
    CONSTRAINT CK_Picking_estado CHECK (estado IN ('ASIGNADO','CONFIRMADO','BLOQUEADO')),
    CONSTRAINT CK_Picking_motivo_dominio CHECK (motivo_bloqueo IS NULL OR motivo_bloqueo IN ('LOTE','CANTIDAD','CONDICION')),
    -- Un picking bloqueado siempre tiene motivo, y uno no bloqueado nunca (RN6)
    CONSTRAINT CK_Picking_motivo_estado CHECK (
        (estado = 'BLOQUEADO' AND motivo_bloqueo IS NOT NULL) OR
        (estado <> 'BLOQUEADO' AND motivo_bloqueo IS NULL)),
    -- Un picking resuelto tiene fecha de resolución posterior a la asignación; uno asignado no
    CONSTRAINT CK_Picking_resolucion CHECK (
        (estado = 'ASIGNADO' AND fecha_hora_resolucion IS NULL) OR
        (estado <> 'ASIGNADO' AND fecha_hora_resolucion IS NOT NULL AND fecha_hora_resolucion >= fecha_hora_asignacion))
);
GO

CREATE TABLE dbo.Caja (
    id_caja             INT IDENTITY(1,1) NOT NULL,
    codigo_qr           VARCHAR(64)       NOT NULL,
    codigo_barras       VARCHAR(30)       NOT NULL,
    id_destino          INT               NOT NULL,
    fecha_hora_armado   DATETIME2(0)      NOT NULL CONSTRAINT DF_Caja_fecha_armado DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Caja PRIMARY KEY (id_caja),
    CONSTRAINT UQ_Caja_codigo_qr UNIQUE (codigo_qr),
    CONSTRAINT UQ_Caja_codigo_barras UNIQUE (codigo_barras),
    CONSTRAINT FK_Caja_Destino FOREIGN KEY (id_destino) REFERENCES dbo.Destino (id_destino)
);
GO

CREATE TABLE dbo.ContenidoCaja (
    id_caja         INT NOT NULL,
    id_picking      INT NOT NULL,
    cantidad        INT NOT NULL,
    CONSTRAINT PK_ContenidoCaja PRIMARY KEY (id_caja, id_picking),
    CONSTRAINT FK_ContenidoCaja_Caja FOREIGN KEY (id_caja) REFERENCES dbo.Caja (id_caja),
    CONSTRAINT FK_ContenidoCaja_Picking FOREIGN KEY (id_picking) REFERENCES dbo.Picking (id_picking),
    CONSTRAINT CK_ContenidoCaja_cantidad CHECK (cantidad > 0)
);
GO

/* ---------------------------------------------------------------------
   TRANSPORTE Y RECEPCIÓN
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Vehiculo (
    id_vehiculo     INT IDENTITY(1,1) NOT NULL,
    patente         VARCHAR(10)       NOT NULL,
    tipo            VARCHAR(30)       NOT NULL,
    capacidad_cajas SMALLINT          NOT NULL,
    refrigerado     BIT               NOT NULL,
    CONSTRAINT PK_Vehiculo PRIMARY KEY (id_vehiculo),
    CONSTRAINT UQ_Vehiculo_patente UNIQUE (patente),
    CONSTRAINT CK_Vehiculo_capacidad CHECK (capacidad_cajas > 0)
);
GO

CREATE TABLE dbo.Conductor (
    id_conductor    INT IDENTITY(1,1) NOT NULL,
    legajo          VARCHAR(10)       NOT NULL,
    nombre          VARCHAR(60)       NOT NULL,
    apellido        VARCHAR(60)       NOT NULL,
    nro_licencia    VARCHAR(20)       NOT NULL,
    CONSTRAINT PK_Conductor PRIMARY KEY (id_conductor),
    CONSTRAINT UQ_Conductor_legajo UNIQUE (legajo),
    CONSTRAINT UQ_Conductor_licencia UNIQUE (nro_licencia)
);
GO

CREATE TABLE dbo.Ruta (
    id_ruta         INT IDENTITY(1,1) NOT NULL,
    fecha           DATE              NOT NULL,
    id_vehiculo     INT               NOT NULL,
    id_conductor    INT               NOT NULL,
    hora_salida     DATETIME2(0)      NULL,
    hora_regreso    DATETIME2(0)      NULL,
    estado          VARCHAR(12)       NOT NULL CONSTRAINT DF_Ruta_estado DEFAULT ('PLANIFICADA'),
    CONSTRAINT PK_Ruta PRIMARY KEY (id_ruta),
    CONSTRAINT FK_Ruta_Vehiculo FOREIGN KEY (id_vehiculo) REFERENCES dbo.Vehiculo (id_vehiculo),
    CONSTRAINT FK_Ruta_Conductor FOREIGN KEY (id_conductor) REFERENCES dbo.Conductor (id_conductor),
    -- Un vehículo o un conductor no puede tener más de una ruta por fecha (RN16)
    CONSTRAINT UQ_Ruta_vehiculo_fecha UNIQUE (id_vehiculo, fecha),
    CONSTRAINT UQ_Ruta_conductor_fecha UNIQUE (id_conductor, fecha),
    CONSTRAINT CK_Ruta_estado CHECK (estado IN ('PLANIFICADA','EN_CURSO','FINALIZADA')),
    CONSTRAINT CK_Ruta_horarios CHECK (hora_regreso IS NULL OR (hora_salida IS NOT NULL AND hora_regreso > hora_salida))
);
GO

CREATE TABLE dbo.Entrega (
    id_entrega          INT IDENTITY(1,1) NOT NULL,
    id_ruta             INT               NOT NULL,
    id_destino          INT               NOT NULL,
    orden_parada        TINYINT           NOT NULL,
    fecha_hora_llegada  DATETIME2(0)      NULL,
    CONSTRAINT PK_Entrega PRIMARY KEY (id_entrega),
    CONSTRAINT FK_Entrega_Ruta FOREIGN KEY (id_ruta) REFERENCES dbo.Ruta (id_ruta),
    CONSTRAINT FK_Entrega_Destino FOREIGN KEY (id_destino) REFERENCES dbo.Destino (id_destino),
    CONSTRAINT UQ_Entrega_ruta_orden UNIQUE (id_ruta, orden_parada),
    CONSTRAINT UQ_Entrega_ruta_destino UNIQUE (id_ruta, id_destino),
    CONSTRAINT CK_Entrega_orden CHECK (orden_parada > 0)
);
GO

CREATE TABLE dbo.CargaDespacho (
    id_carga                INT IDENTITY(1,1) NOT NULL,
    id_caja                 INT               NOT NULL,
    id_entrega              INT               NOT NULL,
    fecha_hora_carga        DATETIME2(0)      NOT NULL CONSTRAINT DF_CargaDespacho_fecha_carga DEFAULT (SYSDATETIME()),
    resultado               VARCHAR(10)       NOT NULL CONSTRAINT DF_CargaDespacho_resultado DEFAULT ('PENDIENTE'),
    fecha_hora_recepcion    DATETIME2(0)      NULL,
    temperatura_recepcion   DECIMAL(4,1)      NULL,
    CONSTRAINT PK_CargaDespacho PRIMARY KEY (id_carga),
    CONSTRAINT FK_CargaDespacho_Caja FOREIGN KEY (id_caja) REFERENCES dbo.Caja (id_caja),
    CONSTRAINT FK_CargaDespacho_Entrega FOREIGN KEY (id_entrega) REFERENCES dbo.Entrega (id_entrega),
    CONSTRAINT UQ_CargaDespacho_caja_entrega UNIQUE (id_caja, id_entrega),
    CONSTRAINT CK_CargaDespacho_resultado CHECK (resultado IN ('PENDIENTE','RECIBIDA','RECHAZADA')),
    -- Una carga resuelta tiene fecha de recepción; una pendiente no tiene fecha ni temperatura (RN15)
    CONSTRAINT CK_CargaDespacho_recepcion CHECK (
        (resultado = 'PENDIENTE' AND fecha_hora_recepcion IS NULL AND temperatura_recepcion IS NULL) OR
        (resultado <> 'PENDIENTE' AND fecha_hora_recepcion IS NOT NULL AND fecha_hora_recepcion >= fecha_hora_carga))
);
GO

-- Una caja tiene a lo sumo una carga activa (pendiente o recibida); las rechazadas
-- quedan como historial y la caja puede volver a cargarse (RN14).
CREATE UNIQUE INDEX UX_CargaDespacho_caja_activa
    ON dbo.CargaDespacho (id_caja)
    WHERE resultado IN ('PENDIENTE','RECIBIDA');
GO

/* ---------------------------------------------------------------------
   INCIDENCIAS (arco exclusivo)
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Incidencia (
    id_incidencia   INT IDENTITY(1,1) NOT NULL,
    etapa           VARCHAR(12)       NOT NULL,
    fecha_hora      DATETIME2(0)      NOT NULL CONSTRAINT DF_Incidencia_fecha DEFAULT (SYSDATETIME()),
    descripcion     VARCHAR(300)      NOT NULL,
    id_pedido       INT               NULL,
    id_picking      INT               NULL,
    id_carga        INT               NULL,
    CONSTRAINT PK_Incidencia PRIMARY KEY (id_incidencia),
    CONSTRAINT FK_Incidencia_Pedido FOREIGN KEY (id_pedido) REFERENCES dbo.Pedido (id_pedido),
    CONSTRAINT FK_Incidencia_Picking FOREIGN KEY (id_picking) REFERENCES dbo.Picking (id_picking),
    CONSTRAINT FK_Incidencia_CargaDespacho FOREIGN KEY (id_carga) REFERENCES dbo.CargaDespacho (id_carga),
    CONSTRAINT CK_Incidencia_etapa CHECK (etapa IN ('PEDIDO','PICKING','TRANSPORTE')),
    -- Exactamente una referencia, coherente con la etapa (RN17)
    CONSTRAINT CK_Incidencia_arco CHECK (
        (etapa = 'PEDIDO'     AND id_pedido IS NOT NULL AND id_picking IS NULL     AND id_carga IS NULL) OR
        (etapa = 'PICKING'    AND id_pedido IS NULL     AND id_picking IS NOT NULL AND id_carga IS NULL) OR
        (etapa = 'TRANSPORTE' AND id_pedido IS NULL     AND id_picking IS NULL     AND id_carga IS NOT NULL))
);
GO

/* ---------------------------------------------------------------------
   ÍNDICES SOBRE CLAVES FORÁNEAS Y CONSULTAS FRECUENTES
   --------------------------------------------------------------------- */

CREATE INDEX IX_Producto_empresa            ON dbo.Producto (id_empresa);
CREATE INDEX IX_Lote_fefo                   ON dbo.Lote (id_producto, estado, fecha_vencimiento) INCLUDE (stock_actual);
CREATE INDEX IX_Lote_zona                   ON dbo.Lote (id_zona);
CREATE INDEX IX_Pedido_destino              ON dbo.Pedido (id_destino);
CREATE INDEX IX_Pedido_comprometida         ON dbo.Pedido (fecha_comprometida) INCLUDE (estado);
CREATE INDEX IX_DetallePedido_producto      ON dbo.DetallePedido (id_producto);
CREATE INDEX IX_Picking_linea               ON dbo.Picking (id_pedido, id_producto) INCLUDE (estado, cantidad);
CREATE INDEX IX_Picking_lote                ON dbo.Picking (id_lote) INCLUDE (estado, cantidad);
CREATE INDEX IX_Picking_operario            ON dbo.Picking (id_operario);
CREATE INDEX IX_Picking_estado              ON dbo.Picking (estado) INCLUDE (motivo_bloqueo, fecha_hora_resolucion);
CREATE INDEX IX_ContenidoCaja_picking       ON dbo.ContenidoCaja (id_picking);
CREATE INDEX IX_Caja_destino                ON dbo.Caja (id_destino);
CREATE INDEX IX_Ruta_conductor              ON dbo.Ruta (id_conductor);
CREATE INDEX IX_Entrega_destino             ON dbo.Entrega (id_destino);
CREATE INDEX IX_CargaDespacho_entrega       ON dbo.CargaDespacho (id_entrega);
CREATE INDEX IX_Incidencia_pedido           ON dbo.Incidencia (id_pedido)  WHERE id_pedido  IS NOT NULL;
CREATE INDEX IX_Incidencia_picking          ON dbo.Incidencia (id_picking) WHERE id_picking IS NOT NULL;
CREATE INDEX IX_Incidencia_carga            ON dbo.Incidencia (id_carga)   WHERE id_carga   IS NOT NULL;
GO

PRINT 'Script 01: estructura creada (17 tablas).';
GO
