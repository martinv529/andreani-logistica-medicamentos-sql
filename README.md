# Andreani — Logística Inteligente de Medicamentos (SQL Server)

Base de datos relacional en **Microsoft SQL Server** para el trabajo práctico de **Ingeniería de Datos I** (UADE, Ingeniería en Informática). Modela el circuito completo de un centro de distribución de medicamentos: pedido, lote, picking con criterio FEFO, empaque en cajas, carga en rutas y recepción de cada caja.

## Problema
En el centro de distribución de Malvinas Argentinas, cada unidad debe poder rastrearse por lote, vencimiento, conservación y destino (normas ANMAT y GMP). La solución centraliza esos datos y hace cumplir las reglas del negocio desde el propio motor de base de datos, no desde la disciplina del usuario.

## Qué incluye
- **17 tablas** normalizadas a 3FN, con 94 restricciones de integridad e índices de soporte.
- **Vistas y funciones** para consultas de trazabilidad y stock.
- **14 procedimientos almacenados** transaccionales que ejecutan cada paso del circuito.
- **4 triggers** que garantizan reglas de empaque, transporte e inmutabilidad del registro.
- **Seguridad:** tres roles (operador, supervisor y auditor).
- **Datos simulados** de un mes de operación.
- **Consultas de KPI:** pedidos entregados completos y en fecha, stock próximo a vencer, bloqueos de picking.
- **66 pruebas automáticas** que validan carga, reglas y circuito completo.

## Orden de ejecución
Ejecutar cada script en SQL Server Management Studio (SQL Server 2017 o superior), en este orden:

| Script | Contenido |
|---|---|
| `01_estructura.sql` | Base de datos `AndreaniLogistica`, tablas, claves, restricciones e índices |
| `02_funciones_vistas.sql` | Funciones y vistas |
| `03_procedimientos.sql` | Procedimientos almacenados del circuito |
| `04_triggers.sql` | Triggers de reglas e integridad |
| `05_datos.sql` | Datos simulados |
| `06_seguridad.sql` | Roles y usuarios |
| `07_consultas_kpis.sql` | Consultas de indicadores |
| `08_pruebas.sql` | Pruebas de validación |

## Informe
`Informe_TP_Andreani.pdf` contiene el diseño completo: requerimientos, modelo de datos, decisiones de diseño, resultados de las pruebas y evidencias de ejecución.

## Tecnologías
SQL Server, T-SQL.

## Contexto
Trabajo práctico grupal (5 integrantes) de Ingeniería de Datos I, UADE.
