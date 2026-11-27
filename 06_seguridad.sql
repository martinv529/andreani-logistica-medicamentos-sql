/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 06: seguridad y control de acceso.

   Modelo: un rol de base de datos por perfil (operador, supervisor,
   auditor) y usuarios de ejemplo asociados a cada rol. Los usuarios se
   crean WITHOUT LOGIN para poder probarlos con EXECUTE AS en cualquier
   instancia; en producción se asociarían a logins de Windows/Active
   Directory (CREATE USER ... FOR LOGIN).

   Principio de mínimo privilegio: ningún perfil modifica tablas en forma
   directa. Las operaciones se hacen a través de procedimientos almacenados,
   que aplican las reglas del negocio (encadenamiento de propiedad: el
   permiso EXECUTE alcanza, sin otorgar permisos sobre las tablas).
   ===================================================================== */

USE AndreaniLogistica;
GO

/* ---------------------------------------------------------------------
   ROLES
   --------------------------------------------------------------------- */

CREATE ROLE rol_operador;
CREATE ROLE rol_supervisor;
CREATE ROLE rol_auditor;
GO

/* ---------------------------------------------------------------------
   OPERADOR: registra ingresos de lotes, picking, empaque, cargas y
   recepciones. Consulta solo la información operativa que necesita.
   --------------------------------------------------------------------- */

GRANT EXECUTE ON dbo.sp_ingresar_lote        TO rol_operador;
GRANT EXECUTE ON dbo.sp_asignar_picking      TO rol_operador;
GRANT EXECUTE ON dbo.sp_confirmar_picking    TO rol_operador;
GRANT EXECUTE ON dbo.sp_crear_caja           TO rol_operador;
GRANT EXECUTE ON dbo.sp_empacar              TO rol_operador;
GRANT EXECUTE ON dbo.sp_cargar_caja          TO rol_operador;
GRANT EXECUTE ON dbo.sp_registrar_recepcion  TO rol_operador;
GRANT EXECUTE ON dbo.sp_registrar_incidencia TO rol_operador;

GRANT SELECT ON dbo.vw_StockLote          TO rol_operador;
GRANT SELECT ON dbo.vw_EstadoCaja         TO rol_operador;
GRANT SELECT ON dbo.vw_AvanceLineaPedido  TO rol_operador;

-- Nunca modifica tablas en forma directa: debe pasar por los procedimientos
DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO rol_operador;
GO

/* ---------------------------------------------------------------------
   SUPERVISOR: valida pedidos, planifica y controla rutas, bloquea lotes
   ante alertas y consulta toda la información, incluidos los indicadores.
   Puede ejecutar todo el circuito, pero tampoco modifica tablas a mano ni
   elimina registros.
   --------------------------------------------------------------------- */

GRANT EXECUTE ON SCHEMA::dbo TO rol_supervisor;     -- todos los procedimientos y funciones escalares
GRANT SELECT  ON SCHEMA::dbo TO rol_supervisor;     -- tablas, vistas y funciones de tabla
DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO rol_supervisor;
GO

/* ---------------------------------------------------------------------
   AUDITOR (Calidad / Regulatorio): solo lectura de la información de
   trazabilidad y control. No ejecuta operaciones ni ve los datos
   personales de operarios y conductores.
   --------------------------------------------------------------------- */

GRANT SELECT ON dbo.vw_Trazabilidad          TO rol_auditor;
GRANT SELECT ON dbo.fn_trazabilidad_lote     TO rol_auditor;
GRANT SELECT ON dbo.fn_cumplimiento_pedidos  TO rol_auditor;
GRANT SELECT ON dbo.vw_StockLote             TO rol_auditor;
GRANT SELECT ON dbo.vw_EstadoCaja            TO rol_auditor;
GRANT SELECT ON dbo.vw_AvanceLineaPedido     TO rol_auditor;
GRANT SELECT ON dbo.Incidencia               TO rol_auditor;

DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO rol_auditor;
DENY EXECUTE ON SCHEMA::dbo TO rol_auditor;
DENY SELECT ON dbo.Operario  TO rol_auditor;
DENY SELECT ON dbo.Conductor TO rol_auditor;
GO

/* ---------------------------------------------------------------------
   USUARIOS DE EJEMPLO
   --------------------------------------------------------------------- */

CREATE USER usr_operador_deposito   WITHOUT LOGIN;
CREATE USER usr_supervisor_turno    WITHOUT LOGIN;
CREATE USER usr_auditor_calidad     WITHOUT LOGIN;
GO

ALTER ROLE rol_operador   ADD MEMBER usr_operador_deposito;
ALTER ROLE rol_supervisor ADD MEMBER usr_supervisor_turno;
ALTER ROLE rol_auditor    ADD MEMBER usr_auditor_calidad;
GO

PRINT 'Script 06: roles, usuarios y permisos creados.';
GO
